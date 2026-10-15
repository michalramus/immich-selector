import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:immich_selector/core/cache/disk_image_cache.dart';

void main() {
  late Directory dir;
  late DiskImageCache cache;

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('disk_image_cache_test');
  });
  tearDown(() => dir.delete(recursive: true));

  DiskImageCache cacheWithBudget(int budgetBytes) =>
      DiskImageCache(directory: dir, budgetBytes: budgetBytes);

  test('fetches once and caches the result', () async {
    cache = cacheWithBudget(1024);
    var calls = 0;
    Future<List<int>> fetch() async {
      calls++;
      return [1, 2, 3];
    }

    expect(await cache.getOrFetch('a', fetch), [1, 2, 3]);
    expect(await cache.getOrFetch('a', fetch), [1, 2, 3]);
    expect(calls, 1);
  });

  test('concurrent misses for the same key fetch only once', () async {
    cache = cacheWithBudget(1024);
    var calls = 0;
    final completer = Completer<List<int>>();
    Future<List<int>> fetch() async {
      calls++;
      return completer.future;
    }

    // Both start before either's fetch resolves - a prefetch and the UI's
    // own on-demand read racing for the same not-yet-cached Asset.
    final first = cache.getOrFetch('a', fetch);
    final second = cache.getOrFetch('a', fetch);
    completer.complete([1, 2, 3]);

    expect(await first, [1, 2, 3]);
    expect(await second, [1, 2, 3]);
    expect(calls, 1);
  });

  test('keeps everything while under budget', () async {
    cache = cacheWithBudget(1024);
    await cache.getOrFetch('a', () async => [1, 2, 3]);
    await cache.getOrFetch('b', () async => [4, 5, 6]);

    expect(dir.listSync(), hasLength(2));
  });

  test('evicts the oldest-mtime file first when over budget', () async {
    cache = cacheWithBudget(3);
    await cache.getOrFetch('a', () async => [1]);
    await _setMtime(dir, 'a', DateTime(2026, 1, 1));
    await cache.getOrFetch('b', () async => [2]);
    await _setMtime(dir, 'b', DateTime(2026, 1, 2));
    await cache.getOrFetch('c', () async => [3]);
    await _setMtime(dir, 'c', DateTime(2026, 1, 3));

    // Budget is 3 bytes; three 1-byte files fit exactly, so nothing is
    // evicted yet.
    expect(dir.listSync(), hasLength(3));

    // A fourth byte tips it over: 'a' is oldest and goes.
    var fetched = false;
    final result = await cache.getOrFetch('d', () async {
      fetched = true;
      return [4];
    });
    expect(result, [4]);
    expect(fetched, isTrue);

    expect(File('${dir.path}/a').existsSync(), isFalse);
    expect(File('${dir.path}/b').existsSync(), isTrue);
    expect(File('${dir.path}/c').existsSync(), isTrue);
    expect(File('${dir.path}/d').existsSync(), isTrue);
  });

  test('re-fetches a key that was evicted', () async {
    cache = cacheWithBudget(1);
    await cache.getOrFetch('a', () async => [1]);
    await _setMtime(dir, 'a', DateTime(2026, 1, 1));

    // Over budget: 'a' gets evicted to make room for 'b'.
    await cache.getOrFetch('b', () async => [2]);
    expect(File('${dir.path}/a').existsSync(), isFalse);

    var calls = 0;
    final result = await cache.getOrFetch('a', () async {
      calls++;
      return [9];
    });
    expect(result, [9]);
    expect(calls, 1);
  });

  test(
    'reading an entry refreshes its recency, sparing it from eviction',
    () async {
      cache = cacheWithBudget(3);
      await cache.getOrFetch('a', () async => [1]);
      await _setMtime(dir, 'a', DateTime(2026, 1, 1));
      await cache.getOrFetch('b', () async => [2]);
      await _setMtime(dir, 'b', DateTime(2026, 1, 2));
      await cache.getOrFetch('c', () async => [3]);
      await _setMtime(dir, 'c', DateTime(2026, 1, 3));

      // Touch 'a' so it is now the most-recently-used, despite having the
      // oldest original mtime.
      await cache.getOrFetch('a', () async => fail('should be cached'));
      await _setMtime(dir, 'a', DateTime(2026, 1, 4));

      // Force an eviction: 'b' is now the oldest untouched entry, not 'a'.
      await cache.getOrFetch('d', () async => [4]);

      expect(File('${dir.path}/a').existsSync(), isTrue);
      expect(File('${dir.path}/b').existsSync(), isFalse);
      expect(File('${dir.path}/c').existsSync(), isTrue);
      expect(File('${dir.path}/d').existsSync(), isTrue);
    },
  );
}

Future<void> _setMtime(Directory dir, String key, DateTime time) =>
    File('${dir.path}/$key').setLastModified(time);
