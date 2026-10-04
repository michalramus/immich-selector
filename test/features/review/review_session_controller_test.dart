import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:immich_selector/core/cache/cache_providers.dart';
import 'package:immich_selector/core/cache/disk_image_cache.dart';
import 'package:immich_selector/core/db/app_database.dart';
import 'package:immich_selector/core/immich/immich_client.dart';
import 'package:immich_selector/features/accounts/accounts_providers.dart';
import 'package:immich_selector/features/review/review_session_controller.dart';
import 'package:immich_selector/features/sources/album.dart';

import '../../support/fake_keychain.dart';
import '../../support/fake_transport.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tempDir;
  late FakeTransport transport;
  late ProviderContainer container;
  late AppDatabase db;

  const supportedServer = {'major': 3, 'minor': 3, 'patch': 0};
  const michalUser = {
    'id': 'user-michal',
    'name': 'Michal',
    'email': 'michal@example.com',
  };
  const owner = AlbumOwner(
    id: 'user-michal',
    displayName: 'Michal',
    assetCount: 0,
    hasAccount: true,
  );

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('review-session-test');
    transport = FakeTransport();
    FakeKeychain.install();
    db = AppDatabase(NativeDatabase.memory());
    container = ProviderContainer(
      overrides: [
        appDatabaseProvider.overrideWithValue(db),
        immichClientFactoryProvider.overrideWithValue(
          (baseUrl) => ImmichClient(baseUrl: baseUrl, transport: transport),
        ),
        diskImageCacheProvider.overrideWith(
          (ref) async =>
              DiskImageCache(directory: tempDir, budgetBytes: 1024 * 1024 * 1024),
        ),
      ],
    );
    addTearDown(container.dispose);
    addTearDown(() => db.close());
    addTearDown(() => tempDir.delete(recursive: true));

    transport.stubJson('/server/version', supportedServer);
    await container.read(accountsServiceProvider).setServerUrl('https://immich.example');
    transport.stubJson('/users/me', michalUser);
    await container.read(accountsServiceProvider).addAccount('secret');
  });

  Map<String, Object?> assetJson(int index) => {
    'id': 'asset-$index',
    'ownerId': 'user-michal',
    'originalFileName': 'asset-$index.jpg',
    // Deliberately out of numeric order on disk; buildReviewSet sorts it.
    'fileCreatedAt': DateTime(2024, 1, index + 1).toIso8601String(),
    'type': 'IMAGE',
  };

  /// A non-shared Album of [count] unstacked Assets, chronological by index,
  /// served in one page from the metadata-search endpoint - the only place
  /// `GET /albums/{id}` doesn't carry an `assets` field.
  Album stubAlbum(int count, {String albumId = 'album-1'}) {
    transport.stubJson('/search/metadata', {
      'assets': {
        'items': List.generate(count, assetJson),
        'count': count,
        'total': count,
        'nextCursor': null,
      },
      'albums': {'items': <Object?>[], 'count': 0, 'total': 0},
    });
    return Album(
      id: albumId,
      name: 'Test Album',
      assetCount: count,
      createdAt: DateTime(2024),
      updatedAt: DateTime(2024),
      viewingAccountId: 'user-michal',
      owners: const [owner],
    );
  }

  /// Every request made of the thumbnail endpoint for [assetId], by size.
  Iterable<String> thumbnailRequests(String assetId) => transport.requests
      .where((r) => r.path == '/assets/$assetId/thumbnail')
      .map((r) => r.query['size']!);

  test('next/previous clamp at the Review Set\'s ends', () async {
    final album = stubAlbum(5);
    final notifier = container.read(reviewSessionProvider(album).notifier);
    await container.read(reviewSessionProvider(album).future);

    await notifier.previous();
    expect(
      container.read(reviewSessionProvider(album)).value!.currentIndex,
      0,
      reason: 'no wraparound past the start',
    );

    for (var i = 0; i < 10; i++) {
      await notifier.next();
    }
    expect(
      container.read(reviewSessionProvider(album)).value!.currentIndex,
      4,
      reason: 'no wraparound past the end',
    );
  });

  test('lastDirection tracks the most recent move', () async {
    final album = stubAlbum(5);
    final notifier = container.read(reviewSessionProvider(album).notifier);
    await container.read(reviewSessionProvider(album).future);

    await notifier.next();
    expect(
      container.read(reviewSessionProvider(album)).value!.lastDirection,
      ReviewDirection.forward,
    );

    await notifier.previous();
    expect(
      container.read(reviewSessionProvider(album)).value!.lastDirection,
      ReviewDirection.backward,
    );
  });

  group('filmstripWindow', () {
    test('clamps at the start', () async {
      final album = stubAlbum(10);
      await container.read(reviewSessionProvider(album).future);
      final state = container.read(reviewSessionProvider(album)).value!;

      expect(
        state.filmstripWindow(3).map((e) => e.assetId),
        ['asset-0', 'asset-1', 'asset-2', 'asset-3'],
      );
    });

    test('centres in the middle', () async {
      final album = stubAlbum(10);
      final notifier = container.read(reviewSessionProvider(album).notifier);
      await container.read(reviewSessionProvider(album).future);
      for (var i = 0; i < 5; i++) {
        await notifier.next();
      }

      final state = container.read(reviewSessionProvider(album)).value!;
      expect(state.currentIndex, 5);
      expect(
        state.filmstripWindow(3).map((e) => e.assetId),
        ['asset-2', 'asset-3', 'asset-4', 'asset-5', 'asset-6', 'asset-7', 'asset-8'],
      );
    });

    test('clamps at the end', () async {
      final album = stubAlbum(10);
      final notifier = container.read(reviewSessionProvider(album).notifier);
      await container.read(reviewSessionProvider(album).future);
      for (var i = 0; i < 20; i++) {
        await notifier.next();
      }

      final state = container.read(reviewSessionProvider(album)).value!;
      expect(state.currentIndex, 9);
      expect(
        state.filmstripWindow(3).map((e) => e.assetId),
        ['asset-6', 'asset-7', 'asset-8', 'asset-9'],
      );
    });
  });

  group('prefetch', () {
    test('after next(), fetches 30 Assets ahead but none behind', () async {
      final album = stubAlbum(60);
      final notifier = container.read(reviewSessionProvider(album).notifier);
      await container.read(reviewSessionProvider(album).future);
      // Settle past the build-time initial prefetch (which itself covers
      // indices 0..29 going forward) before isolating one next() call.
      for (var i = 0; i < 10; i++) {
        await notifier.next();
      }
      transport.requests.clear();

      await notifier.next();
      // currentIndex is now 11; ahead = indices 12..41 (30 Assets), inclusive.
      expect(thumbnailRequests('asset-41'), isNotEmpty);
      expect(thumbnailRequests('asset-42'), isEmpty, reason: '31 Assets ahead is one too many');
      expect(thumbnailRequests('asset-5'), isEmpty, reason: 'behind the direction of travel');

      for (final size in ['thumbnail', 'preview']) {
        expect(thumbnailRequests('asset-20'), contains(size));
      }
    });

    test('after previous(), fetches behind but none ahead', () async {
      final album = stubAlbum(40);
      final notifier = container.read(reviewSessionProvider(album).notifier);
      await container.read(reviewSessionProvider(album).future);
      for (var i = 0; i < 35; i++) {
        await notifier.next();
      }
      // currentIndex is now 35 (clamped at 39... wait, 40 entries -> max 39).
      transport.requests.clear();

      await notifier.previous();
      // currentIndex is now 34; behind = indices 33..4 (30 Assets).
      expect(thumbnailRequests('asset-4'), isNotEmpty);
      expect(thumbnailRequests('asset-3'), isEmpty, reason: '31 Assets behind is one too many');
      expect(thumbnailRequests('asset-39'), isEmpty, reason: 'ahead of the direction of travel');
    });
  });
}
