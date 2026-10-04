import 'dart:io';

import 'package:immich_selector/core/cache/disk_image_cache.dart';

/// Stands in for [DiskImageCache] in tests that shouldn't touch real disk.
///
/// The real cache does genuine disk I/O, which is already proven correct in
/// `disk_image_cache_test.dart`. Driving it for real elsewhere means every
/// `pumpAndSettle` (or `fakeAsync` zone) has to wait on a real async gap that
/// neither `testWidgets`' fake clock nor `fake_async`'s Timer/microtask
/// faking resolves on its own — this sidesteps that entirely.
class InMemoryImageCache extends DiskImageCache {
  InMemoryImageCache() : super(directory: Directory.systemTemp, budgetBytes: 0);

  final Map<String, List<int>> _store = {};

  @override
  Future<List<int>> getOrFetch(
    String key,
    Future<List<int>> Function() fetch,
  ) async => _store[key] ??= await fetch();
}
