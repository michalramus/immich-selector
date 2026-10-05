import 'package:drift/native.dart';
import 'package:fake_async/fake_async.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:immich_selector/core/cache/cache_providers.dart';
import 'package:immich_selector/core/db/app_database.dart';
import 'package:immich_selector/core/immich/immich_client.dart';
import 'package:immich_selector/features/accounts/accounts_providers.dart';
import 'package:immich_selector/features/review/marks_providers.dart';
import 'package:immich_selector/features/review/marks_service.dart';
import 'package:immich_selector/features/review/review_session_controller.dart';
import 'package:immich_selector/features/sources/album.dart';

import '../../support/fake_keychain.dart';
import '../../support/fake_transport.dart';
import '../../support/in_memory_image_cache.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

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
    transport = FakeTransport();
    FakeKeychain.install();
    db = AppDatabase(NativeDatabase.memory());
    container = ProviderContainer(
      overrides: [
        appDatabaseProvider.overrideWithValue(db),
        immichClientFactoryProvider.overrideWithValue(
          (baseUrl) => ImmichClient(baseUrl: baseUrl, transport: transport),
        ),
        diskImageCacheProvider.overrideWith((ref) async => InMemoryImageCache()),
      ],
    );
    // Order matters: container.dispose() must run before db.close() (so
    // LIFO means db.close() is registered first) — marksProvider holds a
    // live drift watch-subscription that needs to be cancelled cleanly by
    // disposing the container before the connection underneath it closes.
    addTearDown(() => db.close());
    addTearDown(container.dispose);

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

  group('dwell', () {
    // fakeAsync lets these drive dwellDuration deterministically rather than
    // really waiting it out. It only fakes Timers/microtasks, not real IO —
    // which is exactly why setUp above uses InMemoryImageCache rather than a
    // real DiskImageCache (see its doc comment).
    //
    // reviewSessionProvider is autoDispose: without a persistent listener,
    // elapsing fake time can fire its pending disposal and silently restart
    // build() mid-test. container.listen(...) pins it, matching what the
    // real screen's ref.watch does for as long as it's on screen.
    void pin(Album album) {
      container.listen(reviewSessionProvider(album), (_, _) {});
      // marksProvider is keepAlive, but its stream still needs a listener to
      // start — without this its first emission may not have landed yet
      // when a test reads it right after a write.
      container.listen(marksProvider, (_, _) {});
    }

    Map<String, MarkState> marksNow() => container.read(marksProvider).value ?? const {};

    test('the initial entry becomes Reviewed once Dwell elapses', () {
      fakeAsync((async) {
        final album = stubAlbum(5);
        pin(album);
        async.flushMicrotasks();

        async.elapse(dwellDuration);
        async.flushMicrotasks();

        expect(marksNow()['asset-0']?.reviewed, isTrue);
      });
    });

    test('moving on before Dwell elapses leaves the old entry Unreviewed', () {
      fakeAsync((async) {
        final album = stubAlbum(5);
        pin(album);
        async.flushMicrotasks();

        container.read(reviewSessionProvider(album).notifier).next();
        async.flushMicrotasks();

        expect(marksNow()['asset-0']?.reviewed, isNot(isTrue));

        async.elapse(dwellDuration);
        async.flushMicrotasks();
        expect(marksNow()['asset-1']?.reviewed, isTrue);
      });
    });

    test('a rapid run of next() calls leaves every intermediate entry Unreviewed', () {
      fakeAsync((async) {
        final album = stubAlbum(10);
        pin(album);
        async.flushMicrotasks();

        final notifier = container.read(reviewSessionProvider(album).notifier);
        for (var i = 0; i < 8; i++) {
          notifier.next();
          async.flushMicrotasks();
        }

        final marks = marksNow();
        for (var i = 0; i < 8; i++) {
          expect(
            marks['asset-$i']?.reviewed,
            isNot(isTrue),
            reason: 'asset-$i flew past under a held key',
          );
        }
      });
    });

    test('toggleKeep marks Keep and implies Reviewed immediately', () {
      fakeAsync((async) {
        final album = stubAlbum(5);
        pin(album);
        async.flushMicrotasks();

        container.read(reviewSessionProvider(album).notifier).toggleKeep();
        async.flushMicrotasks();

        final mark = marksNow()['asset-0']!;
        expect(mark.kept, isTrue);
        expect(mark.reviewed, isTrue);
      });
    });

    test('undoLastMark after toggleKeep restores Unreviewed', () {
      fakeAsync((async) {
        final album = stubAlbum(5);
        pin(album);
        async.flushMicrotasks();

        final notifier = container.read(reviewSessionProvider(album).notifier);
        notifier.toggleKeep();
        async.flushMicrotasks();

        notifier.undoLastMark();
        async.flushMicrotasks();

        final mark = marksNow()['asset-0'];
        expect(mark?.kept ?? false, isFalse);
        expect(mark?.reviewed ?? false, isFalse);
      });
    });

    test('jumpToNextUnreviewed skips Reviewed entries and prefetches from there', () {
      fakeAsync((async) {
        final album = stubAlbum(60);
        pin(album);
        async.flushMicrotasks();

        final notifier = container.read(reviewSessionProvider(album).notifier);
        // Dwell asset-0, then move to and dwell asset-1.
        async.elapse(dwellDuration);
        async.flushMicrotasks();
        notifier.next();
        async.flushMicrotasks();
        async.elapse(dwellDuration);
        async.flushMicrotasks();
        transport.requests.clear();

        notifier.jumpToNextUnreviewed();
        async.flushMicrotasks();

        expect(
          container.read(reviewSessionProvider(album)).value!.currentIndex,
          2,
          reason: 'asset-0 and asset-1 are already Reviewed',
        );
        expect(thumbnailRequests('asset-32'), isNotEmpty);
        expect(thumbnailRequests('asset-33'), isEmpty, reason: '31 Assets ahead is one too many');
      });
    });
  });
}
