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
import 'package:immich_selector/features/review/sessions_providers.dart';
import 'package:immich_selector/features/review/sessions_service.dart';
import 'package:immich_selector/features/sources/album.dart';
import 'package:immich_selector/features/sources/source.dart';
import 'package:immich_selector/features/sources/timeline_query.dart';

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
  const owner = Owner(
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
        diskImageCacheProvider.overrideWith(
          (ref) async => InMemoryImageCache(),
        ),
      ],
    );
    // Order matters: container.dispose() must run before db.close() (so
    // LIFO means db.close() is registered first) — marksProvider holds a
    // live drift watch-subscription that needs to be cancelled cleanly by
    // disposing the container before the connection underneath it closes.
    addTearDown(() => db.close());
    addTearDown(container.dispose);

    transport.stubJson('/server/version', supportedServer);
    await container
        .read(accountsServiceProvider)
        .setServerUrl('https://immich.example');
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
  ///
  /// Returns a [Source] (not a bare [Album]) since that's all this file's
  /// tests ever do with it — every call site below just hands the result
  /// straight to `reviewSessionProvider`.
  Source stubAlbum(int count, {String albumId = 'album-1'}) {
    transport.stubJson('/search/metadata', {
      'assets': {
        'items': List.generate(count, assetJson),
        'count': count,
        'total': count,
        'nextCursor': null,
      },
      'albums': {'items': <Object?>[], 'count': 0, 'total': 0},
    });
    return AlbumSource(
      Album(
        id: albumId,
        name: 'Test Album',
        assetCount: count,
        createdAt: DateTime(2024),
        updatedAt: DateTime(2024),
        viewingAccountId: 'user-michal',
        owners: const [owner],
      ),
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
      expect(
        thumbnailRequests('asset-42'),
        isEmpty,
        reason: '31 Assets ahead is one too many',
      );
      expect(
        thumbnailRequests('asset-5'),
        isEmpty,
        reason: 'behind the direction of travel',
      );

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
      expect(
        thumbnailRequests('asset-3'),
        isEmpty,
        reason: '31 Assets behind is one too many',
      );
      expect(
        thumbnailRequests('asset-39'),
        isEmpty,
        reason: 'ahead of the direction of travel',
      );
    });
  });

  group('selection', () {
    test('a fresh Session selects just the current position', () async {
      final album = stubAlbum(5);
      await container.read(reviewSessionProvider(album).future);

      final state = container.read(reviewSessionProvider(album)).value!;
      expect(state.selectedIndices, {0});
      expect(state.anchorIndex, 0);
    });

    test(
      'a plain next() collapses the selection to the new position',
      () async {
        final album = stubAlbum(5);
        final notifier = container.read(reviewSessionProvider(album).notifier);
        await container.read(reviewSessionProvider(album).future);

        await notifier.extendSelectionNext();
        await notifier.extendSelectionNext();
        await notifier.next();

        final state = container.read(reviewSessionProvider(album)).value!;
        expect(state.currentIndex, 3);
        expect(state.selectedIndices, {3});
        expect(state.anchorIndex, 3);
      },
    );

    test(
      'shift+arrow extends the selection from the anchor, both directions',
      () async {
        final album = stubAlbum(10);
        final notifier = container.read(reviewSessionProvider(album).notifier);
        await container.read(reviewSessionProvider(album).future);

        await notifier.extendSelectionNext();
        await notifier.extendSelectionNext();
        var state = container.read(reviewSessionProvider(album)).value!;
        expect(state.currentIndex, 2);
        expect(state.selectedIndices, {0, 1, 2});
        expect(
          state.anchorIndex,
          0,
          reason: 'anchor stays put across an extend',
        );

        await notifier.extendSelectionPrevious();
        state = container.read(reviewSessionProvider(album)).value!;
        expect(state.currentIndex, 1);
        expect(state.selectedIndices, {0, 1});

        await notifier.extendSelectionPrevious();
        await notifier.extendSelectionPrevious();
        state = container.read(reviewSessionProvider(album)).value!;
        expect(state.currentIndex, -1 + 1, reason: 'clamped at 0');
        expect(state.selectedIndices, {
          0,
        }, reason: 'anchor and current coincide');
      },
    );

    test(
      'toggleIndexSelection adds then removes an index, re-anchoring there',
      () async {
        final album = stubAlbum(10);
        final notifier = container.read(reviewSessionProvider(album).notifier);
        await container.read(reviewSessionProvider(album).future);

        await notifier.toggleIndexSelection(5);
        var state = container.read(reviewSessionProvider(album)).value!;
        expect(state.selectedIndices, {0, 5});
        expect(state.currentIndex, 5);
        expect(state.anchorIndex, 5);

        await notifier.toggleIndexSelection(0);
        state = container.read(reviewSessionProvider(album)).value!;
        expect(state.selectedIndices, {
          5,
        }, reason: 'index 0 was toggled back off');
      },
    );

    test(
      'toggleIndexSelection on the sole selected index leaves it selected',
      () async {
        final album = stubAlbum(10);
        final notifier = container.read(reviewSessionProvider(album).notifier);
        await container.read(reviewSessionProvider(album).future);

        // currentIndex 0 is the only selected index to start; toggling it off
        // must not leave selectedIndices empty.
        await notifier.toggleIndexSelection(0);
        final state = container.read(reviewSessionProvider(album)).value!;
        expect(state.selectedIndices, {0}, reason: 'selection is never empty');
      },
    );

    test(
      'deselecting the current index falls back to a still-selected one',
      () async {
        final album = stubAlbum(10);
        final notifier = container.read(reviewSessionProvider(album).notifier);
        await container.read(reviewSessionProvider(album).future);

        // {0} selected, current 0. Add 5 (selected={0,5}, current=5), then
        // deselect 5 again: current must fall back to 0, not linger on 5 -
        // the index that just left the selection.
        await notifier.toggleIndexSelection(5);
        await notifier.toggleIndexSelection(5);

        final state = container.read(reviewSessionProvider(album)).value!;
        expect(state.selectedIndices, {0});
        expect(
          state.currentIndex,
          0,
          reason: 'current must stay inside the selection',
        );
      },
    );

    test(
      'selectAll selects the whole Review Set without moving current',
      () async {
        final album = stubAlbum(50);
        final notifier = container.read(reviewSessionProvider(album).notifier);
        await container.read(reviewSessionProvider(album).future);
        await notifier.next();

        notifier.selectAll();

        final state = container.read(reviewSessionProvider(album)).value!;
        expect(state.selectedIndices, {for (var i = 0; i < 50; i++) i});
        expect(state.currentIndex, 1, reason: 'selectAll never moves current');
      },
    );

    test(
      'replaceSelection replaces the selection and moves current to it',
      () async {
        final album = stubAlbum(20);
        final notifier = container.read(reviewSessionProvider(album).notifier);
        await container.read(reviewSessionProvider(album).future);
        await notifier.toggleIndexSelection(3);

        await notifier.replaceSelection({7, 8, 9}, current: 8);

        final state = container.read(reviewSessionProvider(album)).value!;
        expect(state.selectedIndices, {7, 8, 9});
        expect(state.currentIndex, 8);
        expect(state.anchorIndex, 8);
      },
    );
  });

  group('bulk marks', () {
    // Reads fresh from the service's own watch stream rather than the cached
    // marksProvider snapshot — this file's "dwell" group below pins and
    // flushes the provider under fakeAsync for synchronous determinism;
    // these tests are real-async, so querying straight off the DB-backed
    // stream (as marks_service_test's own `current()` helper does) avoids
    // racing an unpinned provider's own round trip.
    Future<Map<String, MarkState>> currentMarks() =>
        container.read(marksServiceProvider).watchMarks().first;

    test(
      'toggleKeepOnSelection on a single Asset behaves like toggleKeep',
      () async {
        final album = stubAlbum(5);
        final notifier = container.read(reviewSessionProvider(album).notifier);
        await container.read(reviewSessionProvider(album).future);

        await notifier.toggleKeepOnSelection();

        final mark = (await currentMarks())['asset-0']!;
        expect(mark.kept, isTrue);
        expect(mark.reviewed, isTrue);
      },
    );

    test(
      'toggleKeepOnSelection on a mixed selection marks every Asset Keep',
      () async {
        final album = stubAlbum(5);
        final notifier = container.read(reviewSessionProvider(album).notifier);
        await container.read(reviewSessionProvider(album).future);
        await notifier.toggleKeep(); // asset-0 already Keep
        await notifier.toggleIndexSelection(1);
        await notifier.toggleIndexSelection(2);

        await notifier.toggleKeepOnSelection();

        final marks = await currentMarks();
        for (final id in ['asset-0', 'asset-1', 'asset-2']) {
          expect(marks[id]!.kept, isTrue, reason: '$id should be Keep');
          expect(marks[id]!.reviewed, isTrue);
        }
      },
    );

    test(
      'toggleKeepOnSelection on an all-Keep selection clears all of them',
      () async {
        final album = stubAlbum(5);
        final notifier = container.read(reviewSessionProvider(album).notifier);
        await container.read(reviewSessionProvider(album).future);
        await notifier.toggleIndexSelection(1);
        await notifier.toggleKeepOnSelection(); // marks 0 and 1 Keep

        await notifier.toggleKeepOnSelection(); // all already Keep -> clears

        final marks = await currentMarks();
        for (final id in ['asset-0', 'asset-1']) {
          expect(marks[id]!.kept, isFalse, reason: '$id should be cleared');
          expect(
            marks[id]!.reviewed,
            isTrue,
            reason: '$id becomes Discard, not Unreviewed',
          );
        }
      },
    );

    test(
      'markSelectionReviewed marks the selection Reviewed without Keep',
      () async {
        final album = stubAlbum(5);
        final notifier = container.read(reviewSessionProvider(album).notifier);
        await container.read(reviewSessionProvider(album).future);
        await notifier.toggleIndexSelection(1);

        await notifier.markSelectionReviewed();

        final marks = await currentMarks();
        for (final id in ['asset-0', 'asset-1']) {
          expect(marks[id]!.kept, isFalse);
          expect(marks[id]!.reviewed, isTrue);
        }
      },
    );

    test(
      'markSelectionUnreviewed resets the selection, Keep included',
      () async {
        final album = stubAlbum(5);
        final notifier = container.read(reviewSessionProvider(album).notifier);
        await container.read(reviewSessionProvider(album).future);
        await notifier.toggleIndexSelection(1);
        await notifier.toggleKeepOnSelection();

        await notifier.markSelectionUnreviewed();

        final marks = await currentMarks();
        for (final id in ['asset-0', 'asset-1']) {
          expect(marks[id]?.kept ?? false, isFalse);
          expect(marks[id]?.reviewed ?? false, isFalse);
        }
      },
    );

    test('one undoLastMark call fully reverses a bulk Keep', () async {
      final album = stubAlbum(5);
      final notifier = container.read(reviewSessionProvider(album).notifier);
      await container.read(reviewSessionProvider(album).future);
      await notifier.toggleIndexSelection(1);
      await notifier.toggleIndexSelection(2);
      await notifier.toggleKeepOnSelection();

      await notifier.undoLastMark();

      final marks = await currentMarks();
      for (final id in ['asset-0', 'asset-1', 'asset-2']) {
        expect(marks[id]?.kept ?? false, isFalse);
        expect(marks[id]?.reviewed ?? false, isFalse);
      }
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
    void pin(Source source) {
      container.listen(reviewSessionProvider(source), (_, _) {});
      // marksProvider is keepAlive, but its stream still needs a listener to
      // start — without this its first emission may not have landed yet
      // when a test reads it right after a write.
      container.listen(marksProvider, (_, _) {});
    }

    Map<String, MarkState> marksNow() =>
        container.read(marksProvider).value ?? const {};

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

    test(
      'a rapid run of next() calls leaves every intermediate entry Unreviewed',
      () {
        fakeAsync((async) {
          final album = stubAlbum(10);
          pin(album);
          async.flushMicrotasks();

          final notifier = container.read(
            reviewSessionProvider(album).notifier,
          );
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
      },
    );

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

    test(
      'jumpToNextUnreviewed skips Reviewed entries and prefetches from there',
      () {
        fakeAsync((async) {
          final album = stubAlbum(60);
          pin(album);
          async.flushMicrotasks();

          final notifier = container.read(
            reviewSessionProvider(album).notifier,
          );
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
          expect(
            thumbnailRequests('asset-33'),
            isEmpty,
            reason: '31 Assets ahead is one too many',
          );
        });
      },
    );
  });

  group('TimelineQuerySource', () {
    const partnerUser = {
      'id': 'user-partner',
      'name': 'Partner',
      'email': 'partner@example.com',
    };

    Map<String, Object?> timelineAssetJson(
      String ownerId,
      int index,
      DateTime capturedAt,
    ) => {
      'id': '$ownerId-asset-$index',
      'ownerId': ownerId,
      'originalFileName': '$ownerId-asset-$index.jpg',
      'fileCreatedAt': capturedAt.toIso8601String(),
      'type': 'IMAGE',
    };

    Map<String, Object?> searchPage(List<Map<String, Object?>> items) => {
      'assets': {
        'items': items,
        'count': items.length,
        'total': items.length,
        'nextCursor': null,
      },
      'albums': {'items': <Object?>[], 'count': 0, 'total': 0},
    };

    test(
      'a single-Account Timeline Query builds a Review Set from the search',
      () async {
        transport.stubJson(
          '/search/metadata',
          searchPage([
            timelineAssetJson('user-michal', 0, DateTime(2024, 1, 1)),
            timelineAssetJson('user-michal', 1, DateTime(2024, 1, 2)),
          ]),
        );

        final query = TimelineQuery.year(2024, accountIds: ['user-michal']);
        final state = await container.read(
          reviewSessionProvider(TimelineQuerySource(query)).future,
        );

        expect(state.reviewSet.length, 2);
        expect(
          state.reviewSet.entries.every(
            (e) => e.viewingAccountId == 'user-michal',
          ),
          isTrue,
        );
        expect(state.owners.single.id, 'user-michal');
        expect(state.owners.single.assetCount, 2);
        expect(state.owners.single.hasAccount, isTrue);
      },
    );

    test(
      'Owner.assetCount counts what was actually collected, not the '
      'deprecated total field off the search response',
      () async {
        transport.stubJson(
          '/search/metadata',
          // A server reporting a stale/wrong `total` (deprecated upstream)
          // must not leak into the Owner badge - only `items.length` should.
          {
            'assets': {
              'items': [
                timelineAssetJson('user-michal', 0, DateTime(2024, 1, 1)),
              ],
              'count': 1,
              'total': 999,
              'nextCursor': null,
            },
            'albums': {'items': <Object?>[], 'count': 0, 'total': 0},
          },
        );

        final query = TimelineQuery.year(2024, accountIds: ['user-michal']);
        final state = await container.read(
          reviewSessionProvider(TimelineQuerySource(query)).future,
        );

        expect(state.owners.single.assetCount, 1);
      },
    );

    test(
      'two included Accounts each search separately and merge chronologically',
      () async {
        transport.stubJson('/users/me', partnerUser);
        await container.read(accountsServiceProvider).addAccount(
          'secret-partner',
        );

        transport.stubJsonSequence('/search/metadata', [
          searchPage([
            timelineAssetJson('user-michal', 0, DateTime(2024, 6, 15)),
          ]),
          searchPage([
            timelineAssetJson('user-partner', 0, DateTime(2024, 1, 1)),
            timelineAssetJson('user-partner', 1, DateTime(2024, 12, 31)),
          ]),
        ]);

        final query = TimelineQuery.year(
          2024,
          accountIds: ['user-michal', 'user-partner'],
        );
        final state = await container.read(
          reviewSessionProvider(TimelineQuerySource(query)).future,
        );

        expect(state.reviewSet.entries.map((e) => e.assetId), [
          'user-partner-asset-0',
          'user-michal-asset-0',
          'user-partner-asset-1',
        ]);
        expect(state.reviewSet.entries.map((e) => e.viewingAccountId), [
          'user-partner',
          'user-michal',
          'user-partner',
        ]);

        final searchRequests = transport.requests
            .where((r) => r.path == '/search/metadata')
            .toList();
        expect(searchRequests, hasLength(2));
        expect(
          searchRequests[0].headers['x-api-key'],
          'secret',
          reason: 'user-michal was included first',
        );
        expect(searchRequests[1].headers['x-api-key'], 'secret-partner');

        expect(
          state.owners.map((o) => (o.id, o.assetCount)).toSet(),
          {('user-michal', 1), ('user-partner', 2)},
        );
        expect(state.owners.every((o) => o.hasAccount), isTrue);
      },
    );

    test(
      'sortDescending reverses the merged Review Set, newest first',
      () async {
        transport.stubJson('/users/me', partnerUser);
        await container.read(accountsServiceProvider).addAccount(
          'secret-partner',
        );

        transport.stubJsonSequence('/search/metadata', [
          searchPage([
            timelineAssetJson('user-michal', 0, DateTime(2024, 6, 15)),
          ]),
          searchPage([
            timelineAssetJson('user-partner', 0, DateTime(2024, 1, 1)),
            timelineAssetJson('user-partner', 1, DateTime(2024, 12, 31)),
          ]),
        ]);

        final query = TimelineQuery.year(
          2024,
          accountIds: ['user-michal', 'user-partner'],
          sortDescending: true,
        );
        final state = await container.read(
          reviewSessionProvider(TimelineQuerySource(query)).future,
        );

        expect(state.reviewSet.entries.map((e) => e.assetId), [
          'user-partner-asset-1',
          'user-michal-asset-0',
          'user-partner-asset-0',
        ]);
      },
    );

    test(
      "a Stack on a Timeline Query entry is fetched with its owning Account's key",
      () async {
        transport.stubJson(
          '/search/metadata',
          searchPage([
            {
              ...timelineAssetJson('user-michal', 0, DateTime(2024, 1, 1)),
              'stack': {'id': 'stack-1'},
            },
          ]),
        );
        transport.stubJson('/stacks/stack-1', {
          'id': 'stack-1',
          'primaryAssetId': 'user-michal-asset-0',
          'assets': [
            timelineAssetJson('user-michal', 0, DateTime(2024, 1, 1)),
            timelineAssetJson('user-michal', 2, DateTime(2024, 1, 1)),
          ],
        });

        final query = TimelineQuery.year(2024, accountIds: ['user-michal']);
        await container.read(
          reviewSessionProvider(TimelineQuerySource(query)).future,
        );

        final stackRequest = transport.requests.singleWhere(
          (r) => r.path == '/stacks/stack-1',
        );
        expect(stackRequest.headers['x-api-key'], 'secret');
      },
    );

    test(
      'a Stack member owned by a configured but not-included Account still '
      "resolves, using its own Account's key",
      () async {
        transport.stubJson('/users/me', partnerUser);
        await container.read(accountsServiceProvider).addAccount(
          'secret-partner',
        );

        // Only user-michal is included in the query, but the Stack this
        // search turns up has a member owned by user-partner — configured in
        // this app, just not part of this particular Timeline Query.
        transport.stubJson(
          '/search/metadata',
          searchPage([
            {
              ...timelineAssetJson('user-michal', 0, DateTime(2024, 1, 1)),
              'stack': {'id': 'stack-1'},
            },
          ]),
        );
        transport.stubJson('/stacks/stack-1', {
          'id': 'stack-1',
          'primaryAssetId': 'user-michal-asset-0',
          'assets': [
            timelineAssetJson('user-michal', 0, DateTime(2024, 1, 1)),
            timelineAssetJson('user-partner', 1, DateTime(2024, 1, 1)),
          ],
        });

        final query = TimelineQuery.year(2024, accountIds: ['user-michal']);
        final state = await container.read(
          reviewSessionProvider(TimelineQuerySource(query)).future,
        );

        expect(state.reviewSet.length, 2);
        final partnerEntry = state.reviewSet.entries.singleWhere(
          (e) => e.assetId == 'user-partner-asset-1',
        );
        expect(partnerEntry.viewingAccountId, 'user-partner');
      },
    );

    test(
      'throws when none of the included Accounts has a usable key',
      () async {
        final query = TimelineQuery.year(
          2024,
          accountIds: ['user-never-configured'],
        );

        await expectLater(
          container.read(reviewSessionProvider(TimelineQuerySource(query)).future),
          throwsStateError,
        );
      },
    );
  });

  group('resume and diff (#9)', () {
    void stubAssets(List<int> indices, {String albumId = 'album-resume'}) =>
        transport.stubJson('/search/metadata', {
          'assets': {
            'items': indices.map(assetJson).toList(),
            'count': indices.length,
            'total': indices.length,
            'nextCursor': null,
          },
          'albums': {'items': <Object?>[], 'count': 0, 'total': 0},
        });

    test('a brand-new Session has no diff', () async {
      final album = stubAlbum(3);

      final state = await container.read(reviewSessionProvider(album).future);

      expect(state.diff, isNull);
    });

    test(
      'resuming reports what was added and removed since the last open',
      () async {
        final album = stubAlbum(3); // asset-0, asset-1, asset-2
        await container.read(reviewSessionProvider(album).future);
        container.invalidate(reviewSessionProvider(album));

        stubAssets([0, 1, 3]); // asset-2 gone, asset-3 new

        final state = await container.read(reviewSessionProvider(album).future);

        expect(state.diff, isNotNull);
        expect(state.diff!.added, 1);
        expect(state.diff!.removed, 1);
        expect(
          state.reviewSet.entries.map((e) => e.assetId),
          ['asset-0', 'asset-1', 'asset-3'],
        );
      },
    );

    test('marks survive a resume even as the set changes around them', () async {
      final album = stubAlbum(3);
      final notifier = container.read(reviewSessionProvider(album).notifier);
      await container.read(reviewSessionProvider(album).future);
      await notifier.toggleKeep(); // Keeps asset-0

      container.invalidate(reviewSessionProvider(album));
      stubAssets([0, 1]); // asset-2 dropped, nothing new

      await container.read(reviewSessionProvider(album).future);

      final mark = container.read(marksServiceProvider).stateOf('asset-0');
      expect(mark.kept, isTrue);
    });

    test(
      'resuming always lands at the start, not the first Unreviewed entry',
      () async {
        // Landing on an entry starts Dwelling it (ADR-0004); jumping
        // straight to "first Unreviewed" would make merely resuming/opening
        // a Session silently Discard whatever that entry turned out to be.
        final album = stubAlbum(5);
        final notifier = container.read(reviewSessionProvider(album).notifier);
        await container.read(reviewSessionProvider(album).future);
        await notifier.toggleKeep(); // reviews asset-0
        await notifier.next();
        await notifier.toggleKeep(); // reviews asset-1

        container.invalidate(reviewSessionProvider(album));
        stubAssets([0, 1, 2, 3, 4]);

        final state = await container.read(reviewSessionProvider(album).future);

        expect(state.currentIndex, 0);
      },
    );

    test(
      'a sync failure does not block getting into an otherwise-successful fetch',
      () async {
        final failingContainer = ProviderContainer(
          overrides: [
            appDatabaseProvider.overrideWithValue(db),
            immichClientFactoryProvider.overrideWithValue(
              (baseUrl) => ImmichClient(baseUrl: baseUrl, transport: transport),
            ),
            diskImageCacheProvider.overrideWith(
              (ref) async => InMemoryImageCache(),
            ),
            sessionsServiceProvider.overrideWithValue(
              _ThrowingSessionsService(database: db),
            ),
          ],
        );
        addTearDown(failingContainer.dispose);

        final album = stubAlbum(3);

        final state = await failingContainer.read(
          reviewSessionProvider(album).future,
        );

        expect(state.reviewSet.length, 3);
        expect(state.diff, isNull);
      },
    );
  });
}

/// A stand-in for a sync failure (a locked local DB, disk full) - proves
/// [ReviewSession.build] stays resilient to it rather than turning an Asset
/// fetch that already succeeded into a hard error.
class _ThrowingSessionsService extends SessionsService {
  _ThrowingSessionsService({required super.database});

  @override
  Future<SessionDiff?> sync(Source source, Set<String> currentAssetIds) =>
      throw StateError('simulated sync failure');
}
