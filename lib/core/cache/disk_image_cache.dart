import 'dart:async';
import 'dart:io';

/// Caches fetched image bytes on disk under a size budget.
///
/// There is no separate index: the cache directory's own files are the index.
/// A file's mtime is its recency (touched on every read, stamped on every
/// write) and its length is its size, so eviction just lists the directory —
/// nothing can drift out of sync with a record that does not exist.
class DiskImageCache {
  DiskImageCache({required this.directory, required this.budgetBytes}) {
    directory.createSync(recursive: true);
  }

  final Directory directory;

  /// Total bytes this cache may hold before it evicts least-recently-used
  /// entries.
  final int budgetBytes;

  /// Fetches for a key not yet written to disk, keyed so a second caller
  /// for the same key awaits the first's result instead of fetching again.
  /// A prefetch and the UI's own on-demand read routinely race for the same
  /// Asset, and without this both would miss the (not-yet-written) file.
  final Map<String, Future<List<int>>> _inFlight = {};

  /// Returns the cached bytes for [key], fetching and storing them via
  /// [fetch] if [key] has never been cached (or was evicted).
  Future<List<int>> getOrFetch(
    String key,
    Future<List<int>> Function() fetch,
  ) async {
    final file = _fileFor(key);
    if (file.existsSync()) {
      await file.setLastModified(DateTime.now());
      return file.readAsBytes();
    }

    if (_inFlight[key] case final pending?) return pending;

    final future = _fetchAndStore(file, fetch);
    _inFlight[key] = future;
    try {
      return await future;
    } finally {
      // Already resolved by the time we get here - discarding it, not
      // awaiting another async operation.
      unawaited(_inFlight.remove(key));
    }
  }

  Future<List<int>> _fetchAndStore(
    File file,
    Future<List<int>> Function() fetch,
  ) async {
    final bytes = await fetch();
    await file.writeAsBytes(bytes);
    await _evictIfOverBudget();
    return bytes;
  }

  Future<void> _evictIfOverBudget() async {
    final entries =
        directory
            .listSync()
            .whereType<File>()
            .map((f) => (file: f, stat: f.statSync()))
            .toList()
          ..sort((a, b) => a.stat.modified.compareTo(b.stat.modified));

    var total = entries.fold<int>(0, (sum, e) => sum + e.stat.size);
    for (final entry in entries) {
      if (total <= budgetBytes) break;
      total -= entry.stat.size;
      await entry.file.delete();
    }
  }

  /// Keys are Asset ids and a size tag (e.g. `"<assetId>.thumbnail"`); both
  /// are server-issued and URL-safe, but encoding away any stray path
  /// separator keeps a hostile or malformed key from writing outside the
  /// cache directory.
  File _fileFor(String key) =>
      File('${directory.path}/${Uri.encodeComponent(key)}');
}
