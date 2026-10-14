import 'package:drift/native.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:immich_selector/core/cache/cache_providers.dart';
import 'package:immich_selector/core/db/app_database.dart';
import 'package:immich_selector/core/immich/immich_client.dart';
import 'package:immich_selector/features/accounts/accounts_providers.dart';
import 'package:immich_selector/features/execute/execute_screen.dart';
import 'package:immich_selector/features/review/review_screen.dart';
import 'package:immich_selector/features/review/review_session_controller.dart';
import 'package:immich_selector/features/review/sessions_providers.dart';
import 'package:immich_selector/features/review/video_playback.dart';
import 'package:immich_selector/features/review/video_providers.dart';
import 'package:immich_selector/features/sources/album.dart';
import 'package:immich_selector/features/sources/source.dart';
import 'package:immich_selector/features/sources/timeline_query.dart';

import '../../support/fake_keychain.dart';
import '../../support/fake_transport.dart';
import '../../support/fake_video_playback.dart';
import '../../support/in_memory_image_cache.dart';

/// A minimal valid 1x1 transparent PNG, so `Image.memory` decodes cleanly
/// rather than reporting a decode error for every stubbed thumbnail/preview.
const _onePixelPng = <int>[
  0x89,
  0x50,
  0x4E,
  0x47,
  0x0D,
  0x0A,
  0x1A,
  0x0A,
  0x00,
  0x00,
  0x00,
  0x0D,
  0x49,
  0x48,
  0x44,
  0x52,
  0x00,
  0x00,
  0x00,
  0x01,
  0x00,
  0x00,
  0x00,
  0x01,
  0x08,
  0x06,
  0x00,
  0x00,
  0x00,
  0x1F,
  0x15,
  0xC4,
  0x89,
  0x00,
  0x00,
  0x00,
  0x0A,
  0x49,
  0x44,
  0x41,
  0x54,
  0x78,
  0x9C,
  0x63,
  0x00,
  0x01,
  0x00,
  0x00,
  0x05,
  0x00,
  0x01,
  0x0D,
  0x0A,
  0x2D,
  0xB4,
  0x00,
  0x00,
  0x00,
  0x00,
  0x49,
  0x45,
  0x4E,
  0x44,
  0xAE,
  0x42,
  0x60,
  0x82,
];

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late FakeTransport transport;
  late AppDatabase db;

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

  Map<String, Object?> assetJson(
    int index, {
    Map<String, Object?>? stack,
    Map<String, Object?>? exifInfo,
    String type = 'IMAGE',
  }) => {
    'id': 'asset-$index',
    'ownerId': 'user-michal',
    'originalFileName': 'asset-$index.jpg',
    'fileCreatedAt': DateTime(2024, 1, index + 1).toIso8601String(),
    'type': type,
    'stack': ?stack,
    'exifInfo': ?exifInfo,
  };

  /// The Album's Assets come from the metadata-search endpoint, not
  /// `/albums/{id}` - that carries no `assets` field.
  void stubSearch(List<Map<String, Object?>> assets) {
    transport.stubJson('/search/metadata', {
      'assets': {
        'items': assets,
        'count': assets.length,
        'total': assets.length,
        'nextCursor': null,
      },
      'albums': {'items': <Object?>[], 'count': 0, 'total': 0},
    });
  }

  Album stubAlbum(int count, {String albumId = 'album-1'}) {
    stubSearch(List.generate(count, assetJson));
    for (var i = 0; i < count; i++) {
      transport.stubBytes('/assets/asset-$i/thumbnail', _onePixelPng);
    }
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

  /// A Review Set opening with [videoCount] video Assets, optionally
  /// followed by photos so a test can move off a video without the Review
  /// Set ending.
  Album stubVideoAlbum({int videoCount = 1, int photoCount = 0}) {
    final assets = [
      for (var i = 0; i < videoCount; i++) assetJson(i, type: 'VIDEO'),
      for (var i = videoCount; i < videoCount + photoCount; i++) assetJson(i),
    ];
    stubSearch(assets);
    for (var i = 0; i < assets.length; i++) {
      transport.stubBytes('/assets/asset-$i/thumbnail', _onePixelPng);
    }
    return Album(
      id: 'album-1',
      name: 'Test Album',
      assetCount: assets.length,
      createdAt: DateTime(2024),
      updatedAt: DateTime(2024),
      viewingAccountId: 'user-michal',
      owners: const [owner],
    );
  }

  Future<ProviderContainer> buildContainer({
    VideoPlaybackFactory? videoPlaybackFactory,
  }) async {
    transport = FakeTransport();
    FakeKeychain.install();
    db = AppDatabase(NativeDatabase.memory());
    final container = ProviderContainer(
      overrides: [
        appDatabaseProvider.overrideWithValue(db),
        immichClientFactoryProvider.overrideWithValue(
          (baseUrl) => ImmichClient(baseUrl: baseUrl, transport: transport),
        ),
        diskImageCacheProvider.overrideWith(
          (ref) async => InMemoryImageCache(),
        ),
        if (videoPlaybackFactory != null)
          videoPlaybackFactoryProvider.overrideWithValue(videoPlaybackFactory),
      ],
    );
    // Order matters: container.dispose() must run before db.close() (so
    // LIFO means db.close() is registered first) — marksProvider holds a
    // live drift watch-subscription that needs to be cancelled cleanly by
    // disposing the container before the connection underneath it closes.
    addTearDown(() => db.close());
    addTearDown(container.dispose);

    transport.stubJson('/server/version', {'major': 3, 'minor': 3, 'patch': 0});
    await container
        .read(accountsServiceProvider)
        .setServerUrl('https://immich.example');
    transport.stubJson('/users/me', michalUser);
    await container.read(accountsServiceProvider).addAccount('secret');
    return container;
  }

  Future<void> pumpReviewScreen(
    WidgetTester tester,
    ProviderContainer container,
    Album album,
  ) async {
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(home: ReviewScreen(source: AlbumSource(album))),
      ),
    );
    await tester.pumpAndSettle();
  }

  /// Unmounts the screen inside the test body, before it returns.
  ///
  /// Two things need to have settled before the test framework's end-of-test
  /// pending-timer check runs, or it fails: the Dwell `Timer` a `ReviewSession`
  /// always has pending for whatever Asset is current (pump past it so it
  /// fires rather than being left pending), and `marksProvider`'s drift
  /// watch-stream, which schedules a zero-duration timer of its own when it
  /// closes on unmount (same reason `accounts_screen_test.dart`'s
  /// `screenTest` helper does this).
  Future<void> unmount(WidgetTester tester) async {
    await tester.pump(dwellDuration);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
  }

  String countsText(WidgetTester tester) =>
      tester.widget<Text>(find.byKey(const Key('review-counts'))).data!;

  Future<void> pressCmdZ(WidgetTester tester) async {
    await tester.sendKeyDownEvent(LogicalKeyboardKey.meta);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyZ);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.meta);
    await tester.pumpAndSettle();
  }

  testWidgets("shows the current entry's filename, date and Owner", (
    tester,
  ) async {
    final container = await buildContainer();
    final album = stubAlbum(3);

    await pumpReviewScreen(tester, container, album);

    expect(find.text('asset-0.jpg'), findsOne);
    expect(find.text('2024-01-01'), findsOne);
    expect(find.text('Michal'), findsOne);

    await unmount(tester);
  });

  testWidgets('shows a camera label when Immich reports one', (tester) async {
    final container = await buildContainer();
    stubSearch([
      assetJson(0, exifInfo: {'make': 'Canon', 'model': 'EOS R5'}),
    ]);
    transport.stubBytes('/assets/asset-0/thumbnail', _onePixelPng);
    final album = Album(
      id: 'album-1',
      name: 'Test Album',
      assetCount: 1,
      createdAt: DateTime(2024),
      updatedAt: DateTime(2024),
      viewingAccountId: 'user-michal',
      owners: [owner],
    );

    await pumpReviewScreen(tester, container, album);

    expect(find.text('Canon EOS R5'), findsOne);

    await unmount(tester);
  });

  group('session diff banner (#9)', () {
    testWidgets('shows nothing for a brand-new Session', (tester) async {
      final container = await buildContainer();
      final album = stubAlbum(3);

      await pumpReviewScreen(tester, container, album);

      expect(find.byKey(const Key('session-diff-banner-text')), findsNothing);

      await unmount(tester);
    });

    testWidgets(
      'reports what changed since last open, and dismisses',
      (tester) async {
        final container = await buildContainer();
        final album = Album(
          id: 'album-1',
          name: 'Test Album',
          assetCount: 3,
          createdAt: DateTime(2024),
          updatedAt: DateTime(2024),
          viewingAccountId: 'user-michal',
          owners: const [owner],
        );
        final source = AlbumSource(album);

        // A previous open saw asset-0/1/2.
        await container
            .read(sessionsServiceProvider)
            .sync(source, {'asset-0', 'asset-1', 'asset-2'});

        // This fresh fetch drops asset-2 and adds asset-3.
        stubSearch([assetJson(0), assetJson(1), assetJson(3)]);
        for (final i in [0, 1, 3]) {
          transport.stubBytes('/assets/asset-$i/thumbnail', _onePixelPng);
        }

        await pumpReviewScreen(tester, container, album);

        expect(
          find.text('1 new, 1 gone since you last reviewed this.'),
          findsOne,
        );

        await tester.tap(find.byKey(const Key('session-diff-banner-dismiss')));
        await tester.pumpAndSettle();

        expect(find.byKey(const Key('session-diff-banner-text')), findsNothing);

        await unmount(tester);
      },
    );
  });

  group('Asset info panel (#10)', () {
    testWidgets('I opens it; I again closes it', (tester) async {
      final container = await buildContainer();
      final album = stubAlbum(1);
      transport.stubJson('/assets/asset-0', {
        'originalPath': '/photos/asset-0.jpg',
        'width': 100,
        'height': 100,
      });
      transport.stubJson('/albums', <Object?>[]);

      await pumpReviewScreen(tester, container, album);
      expect(find.byKey(const Key('asset-info-panel')), findsNothing);

      await tester.sendKeyEvent(LogicalKeyboardKey.keyI);
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('asset-info-panel')), findsOne);

      await tester.sendKeyEvent(LogicalKeyboardKey.keyI);
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('asset-info-panel')), findsNothing);

      await unmount(tester);
    });

    testWidgets(
      'shows full EXIF, GPS, file size, original path and people',
      (tester) async {
        final container = await buildContainer();
        final album = stubAlbum(1);
        transport.stubJson('/assets/asset-0', {
          'originalPath': '/photos/2024/asset-0.jpg',
          'width': 4032,
          'height': 3024,
          'people': [
            {'id': 'person-1', 'name': 'Alex'},
          ],
          'exifInfo': {
            'fileSizeInByte': 2097152,
            'iso': 200,
            'fNumber': 1.8,
            'exposureTime': '1/250',
            'lensModel': 'RF35mm F1.8',
            'latitude': 51.5,
            'longitude': -0.12,
            'city': 'London',
            'country': 'United Kingdom',
          },
        });
        transport.stubJson('/albums', <Object?>[]);

        await pumpReviewScreen(tester, container, album);
        await tester.sendKeyEvent(LogicalKeyboardKey.keyI);
        await tester.pumpAndSettle();

        expect(find.text('4032 × 3024'), findsOne);
        expect(find.text('200'), findsOne);
        expect(find.text('f/1.8'), findsOne);
        expect(find.text('1/250'), findsOne);
        expect(find.text('RF35mm F1.8'), findsOne);
        expect(find.text('2.0 MB'), findsOne);
        expect(find.text('/photos/2024/asset-0.jpg'), findsOne);
        expect(find.text('51.50000, -0.12000'), findsOne);
        expect(find.text('London, United Kingdom'), findsOne);
        expect(find.text('Alex'), findsOne);
        expect(find.text('Not in any Album'), findsOne);

        await unmount(tester);
      },
    );

    testWidgets('shows the Album(s) the Asset belongs to', (tester) async {
      final container = await buildContainer();
      final album = stubAlbum(1);
      transport.stubJson('/assets/asset-0', {
        'originalPath': '/photos/asset-0.jpg',
        'width': 100,
        'height': 100,
      });
      transport.stubJson('/albums', [
        {
          'id': 'album-other',
          'albumName': 'Family holiday',
          'assetCount': 10,
          'createdAt': '2024-01-01T00:00:00.000Z',
          'updatedAt': '2024-01-01T00:00:00.000Z',
          'albumUsers': [
            {'user': michalUser, 'role': 'editor'},
          ],
          'shared': false,
        },
      ]);

      await pumpReviewScreen(tester, container, album);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyI);
      await tester.pumpAndSettle();

      expect(find.text('Family holiday'), findsOne);
      expect(find.text('Not in any Album'), findsNothing);

      await unmount(tester);
    });

    testWidgets(
      'the AppBar toggle button opens and closes it, same as I',
      (tester) async {
        final container = await buildContainer();
        final album = stubAlbum(1);
        transport.stubJson('/assets/asset-0', {
          'originalPath': '/photos/asset-0.jpg',
          'width': 100,
          'height': 100,
        });
        transport.stubJson('/albums', <Object?>[]);

        await pumpReviewScreen(tester, container, album);
        expect(find.byKey(const Key('asset-info-panel')), findsNothing);

        await tester.tap(find.byKey(const Key('toggle-info-panel-button')));
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('asset-info-panel')), findsOne);

        await tester.tap(find.byKey(const Key('toggle-info-panel-button')));
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('asset-info-panel')), findsNothing);

        await unmount(tester);
      },
    );

    testWidgets("shows each Album's thumbnail", (tester) async {
      final container = await buildContainer();
      final album = stubAlbum(1);
      transport.stubJson('/assets/asset-0', {
        'originalPath': '/photos/asset-0.jpg',
        'width': 100,
        'height': 100,
      });
      transport.stubJson('/albums', [
        {
          'id': 'album-other',
          'albumName': 'Family holiday',
          'assetCount': 10,
          'albumThumbnailAssetId': 'asset-thumb',
          'createdAt': '2024-01-01T00:00:00.000Z',
          'updatedAt': '2024-01-01T00:00:00.000Z',
          'albumUsers': [
            {'user': michalUser, 'role': 'editor'},
          ],
          'shared': false,
        },
      ]);
      transport.stubBytes('/assets/asset-thumb/thumbnail', _onePixelPng);

      await pumpReviewScreen(tester, container, album);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyI);
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('album-thumbnail-asset-thumb')), findsOne);

      await unmount(tester);
    });

    testWidgets('available for a Timeline Query Source too', (tester) async {
      final container = await buildContainer();
      stubSearch([assetJson(0)]);
      transport.stubJson('/assets/asset-0', {
        'originalPath': '/photos/asset-0.jpg',
        'width': 200,
        'height': 150,
      });
      transport.stubJson('/albums', <Object?>[]);

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp(
            home: ReviewScreen(
              source: TimelineQuerySource(
                TimelineQuery(accountIds: const ['user-michal']),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.sendKeyEvent(LogicalKeyboardKey.keyI);
      await tester.pumpAndSettle();

      expect(find.text('200 × 150'), findsOne);

      await unmount(tester);
    });
  });

  testWidgets('→ advances to the next entry, ← moves back', (tester) async {
    final container = await buildContainer();
    final album = stubAlbum(3);

    await pumpReviewScreen(tester, container, album);
    expect(find.text('asset-0.jpg'), findsOne);

    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pumpAndSettle();
    expect(find.text('asset-1.jpg'), findsOne);
    expect(find.text('asset-0.jpg'), findsNothing);

    await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
    await tester.pumpAndSettle();
    expect(find.text('asset-0.jpg'), findsOne);

    await unmount(tester);
  });

  testWidgets('clicking a filmstrip thumbnail jumps straight to that Asset', (
    tester,
  ) async {
    final container = await buildContainer();
    final album = stubAlbum(5);

    await pumpReviewScreen(tester, container, album);
    expect(find.text('asset-0.jpg'), findsOne);

    // Tile width 96 plus its 4px margin on both sides - see _tileExtent.
    const tileExtent = 104.0;
    final topLeft = tester.getTopLeft(find.byType(ListView));
    await tester.tapAt(
      topLeft + const Offset(3 * tileExtent + tileExtent / 2, 48),
    );
    await tester.pumpAndSettle();

    expect(find.text('asset-3.jpg'), findsOne);

    await unmount(tester);
  });

  testWidgets(
    'dragging the filmstrip reveals Assets far beyond the current position',
    (tester) async {
      final container = await buildContainer();
      // More than the old fixed window (a radius of 15 either side, so 31
      // entries) ever rendered — regression coverage for that window
      // trapping a scroll/drag at its edge instead of reaching the actual
      // end of the Review Set.
      final album = stubAlbum(50);
      await pumpReviewScreen(tester, container, album);

      expect(find.byKey(const Key('filmstrip-tile-asset-49')), findsNothing);

      const tileExtent = 104.0;
      await tester.drag(
        find.byType(ListView),
        const Offset(-50 * tileExtent, 0),
      );
      await tester.pumpAndSettle();

      expect(
        find.byKey(const Key('filmstrip-tile-asset-49')),
        findsOne,
        reason: 'the last Asset should be reachable by scrolling alone',
      );

      await unmount(tester);
    },
  );

  testWidgets(
    'right-click a filmstrip thumbnail selects it and opens the menu',
    (tester) async {
      final container = await buildContainer();
      final album = stubAlbum(5);
      await pumpReviewScreen(tester, container, album);
      // Settling the initial mount already earns asset-0 Reviewed via Dwell.
      expect(countsText(tester), 'Keep 0 · Discard 1 · Unreviewed 4');

      const tileExtent = 104.0;
      final topLeft = tester.getTopLeft(find.byType(ListView));
      await tester.tapAt(
        topLeft + const Offset(2 * tileExtent + tileExtent / 2, 48),
        buttons: kSecondaryButton,
        kind: PointerDeviceKind.mouse,
      );
      await tester.pumpAndSettle();
      expect(find.text('Toggle Keep (Space)'), findsOne);

      await tester.tap(find.text('Toggle Keep (Space)'));
      await tester.pumpAndSettle();
      expect(countsText(tester), 'Keep 1 · Discard 1 · Unreviewed 3');

      await unmount(tester);
    },
  );

  testWidgets('a Stacked entry shows its badge', (tester) async {
    final container = await buildContainer();
    stubSearch([
      assetJson(0, stack: {'id': 'stack-1'}),
    ]);
    transport.stubJson('/stacks/stack-1', {
      'id': 'stack-1',
      'primaryAssetId': 'asset-0',
      'assets': [assetJson(0), assetJson(1)],
    });
    transport.stubBytes('/assets/asset-0/thumbnail', _onePixelPng);
    transport.stubBytes('/assets/asset-1/thumbnail', _onePixelPng);
    final album = Album(
      id: 'album-1',
      name: 'Test Album',
      assetCount: 1,
      createdAt: DateTime(2024),
      updatedAt: DateTime(2024),
      viewingAccountId: 'user-michal',
      owners: [owner],
    );

    await pumpReviewScreen(tester, container, album);

    expect(find.byKey(const Key('stacked-badge')), findsWidgets);

    await unmount(tester);
  });

  testWidgets('space marks Keep; pressing it again clears it', (tester) async {
    final container = await buildContainer();
    final album = stubAlbum(3);
    await pumpReviewScreen(tester, container, album);

    await tester.sendKeyEvent(LogicalKeyboardKey.space);
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('keep-badge')), findsOne);
    expect(find.byKey(const Key('kept-badge')), findsOne);

    await tester.sendKeyEvent(LogicalKeyboardKey.space);
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('keep-badge')), findsNothing);
    expect(find.byKey(const Key('kept-badge')), findsNothing);

    await unmount(tester);
  });

  testWidgets(
    'Dwell earns Reviewed only once an entry stays current long enough',
    (tester) async {
      final container = await buildContainer();
      final album = stubAlbum(3);
      await pumpReviewScreen(tester, container, album);

      await tester.pump(dwellDuration);
      await tester.pumpAndSettle();

      // asset-0 dwelled without being Kept: Discard. asset-1/asset-2 were
      // never current, so they stay Unreviewed.
      expect(countsText(tester), 'Keep 0 · Discard 1 · Unreviewed 2');

      await unmount(tester);
    },
  );

  testWidgets('holding → rapidly leaves every intermediate entry Unreviewed', (
    tester,
  ) async {
    final container = await buildContainer();
    final album = stubAlbum(5);
    await pumpReviewScreen(tester, container, album);
    // Settling the initial mount can itself cross the Dwell period for
    // whichever Asset landed current first — not what this test is about —
    // so compare against whatever that left behind rather than assuming
    // everything starts Unreviewed.
    final before = countsText(tester);

    for (var i = 0; i < 4; i++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await tester.pump();
    }

    expect(
      countsText(tester),
      before,
      reason: 'flying through four Assets with no elapsed time earns nothing',
    );

    await unmount(tester);
  });

  testWidgets('N jumps to the next Unreviewed entry, skipping Reviewed ones', (
    tester,
  ) async {
    final container = await buildContainer();
    final album = stubAlbum(5);
    await pumpReviewScreen(tester, container, album);

    // Keep asset-0 (Keep implies Reviewed, no Dwell wait needed).
    await tester.sendKeyEvent(LogicalKeyboardKey.space);
    await tester.pump();

    // Dwell asset-1 Reviewed (as a Discard) too.
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pump(dwellDuration);
    await tester.pumpAndSettle();

    await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
    await tester.pump();

    await tester.sendKeyEvent(LogicalKeyboardKey.keyN);
    await tester.pumpAndSettle();

    expect(
      find.text('asset-2.jpg'),
      findsOne,
      reason: 'skips the already-Reviewed asset-0 and asset-1',
    );

    await unmount(tester);
  });

  testWidgets('cmd+Z undoes the last Keep', (tester) async {
    final container = await buildContainer();
    final album = stubAlbum(3);
    await pumpReviewScreen(tester, container, album);
    // Settling the initial mount can itself earn asset-0 Reviewed via Dwell
    // before anything is pressed — undo should restore exactly that prior
    // state, not force it back to Unreviewed.
    final before = countsText(tester);

    await tester.sendKeyEvent(LogicalKeyboardKey.space);
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('keep-badge')), findsOne);

    await pressCmdZ(tester);

    expect(find.byKey(const Key('keep-badge')), findsNothing);
    expect(countsText(tester), before);

    await unmount(tester);
  });

  testWidgets('cmd+↵ opens the Execute screen', (tester) async {
    final container = await buildContainer();
    final album = stubAlbum(3);
    await pumpReviewScreen(tester, container, album);

    await tester.sendKeyDownEvent(LogicalKeyboardKey.meta);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.meta);
    await tester.pumpAndSettle();

    expect(find.byType(ExecuteScreen), findsOne);

    await unmount(tester);
  });

  testWidgets('the AppBar Execute button opens the Execute screen', (
    tester,
  ) async {
    final container = await buildContainer();
    final album = stubAlbum(3);
    await pumpReviewScreen(tester, container, album);

    await tester.tap(find.byKey(const Key('open-execute-button')));
    await tester.pumpAndSettle();

    expect(find.byType(ExecuteScreen), findsOne);

    await unmount(tester);
  });

  testWidgets(
    'live counts reflect Keep and Dwell-earned Discard as they happen',
    (tester) async {
      final container = await buildContainer();
      final album = stubAlbum(3);
      await pumpReviewScreen(tester, container, album);
      // Settling the initial mount already earns asset-0 Reviewed via Dwell.
      expect(countsText(tester), 'Keep 0 · Discard 1 · Unreviewed 2');

      await tester.sendKeyEvent(LogicalKeyboardKey.space);
      await tester.pumpAndSettle();
      expect(countsText(tester), 'Keep 1 · Discard 0 · Unreviewed 2');

      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await tester.pump(dwellDuration);
      await tester.pumpAndSettle();
      expect(countsText(tester), 'Keep 1 · Discard 1 · Unreviewed 1');

      await unmount(tester);
    },
  );

  testWidgets(
    'right-click on the image opens a menu that acts on the selection',
    (tester) async {
      final container = await buildContainer();
      final album = stubAlbum(3);
      await pumpReviewScreen(tester, container, album);
      // Settling the initial mount already earns asset-0 Reviewed via Dwell.
      expect(countsText(tester), 'Keep 0 · Discard 1 · Unreviewed 2');

      await tester.tapAt(
        tester.getCenter(find.byType(InteractiveViewer)),
        buttons: kSecondaryButton,
        kind: PointerDeviceKind.mouse,
      );
      await tester.pumpAndSettle();
      expect(find.text('Toggle Keep (Space)'), findsOne);

      await tester.tap(find.text('Toggle Keep (Space)'));
      await tester.pumpAndSettle();
      expect(countsText(tester), 'Keep 1 · Discard 0 · Unreviewed 2');

      await unmount(tester);
    },
  );

  testWidgets('zoom keys adjust the view and fetch full resolution past fit', (
    tester,
  ) async {
    final container = await buildContainer();
    final album = stubAlbum(1);
    transport.stubBytes('/assets/asset-0/original', _onePixelPng);
    await pumpReviewScreen(tester, container, album);

    await tester.sendKeyEvent(LogicalKeyboardKey.digit0);
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.equal);
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.digit1);
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.minus);
    await tester.pumpAndSettle();

    expect(
      transport.requests.any((r) => r.path == '/assets/asset-0/original'),
      isTrue,
      reason: 'zooming in past fit should fetch the full-resolution original',
    );

    await unmount(tester);
  });

  group('video playback (#6)', () {
    // Populated by the FakeVideoPlayback factory each test's container
    // overrides with — one entry per Asset the Reviewer has landed on,
    // since a real media_kit Player cannot exist under flutter test
    // (ADR-0007) and so cannot be inspected any other way.
    late List<FakeVideoPlayback> createdVideos;

    Future<ProviderContainer> buildContainerWithVideo() async {
      createdVideos = [];
      return buildContainer(
        videoPlaybackFactory: () {
          final fake = FakeVideoPlayback();
          createdVideos.add(fake);
          return fake;
        },
      );
    }

    testWidgets('space marks a video Keep without ever touching playback', (
      tester,
    ) async {
      final container = await buildContainerWithVideo();
      final album = stubVideoAlbum();
      await pumpReviewScreen(tester, container, album);

      await tester.sendKeyEvent(LogicalKeyboardKey.space);
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('keep-badge')), findsOne);
      expect(createdVideos.single.playOrPauseCalls, 0);

      await unmount(tester);
    });

    testWidgets('opens with the video playback URL and the API key header', (
      tester,
    ) async {
      final container = await buildContainerWithVideo();
      final album = stubVideoAlbum();
      await pumpReviewScreen(tester, container, album);

      final video = createdVideos.single;
      expect(
        video.openedUrl,
        Uri.parse('https://immich.example/api/assets/asset-0/video/playback'),
      );
      expect(video.openedHeaders, containsPair('x-api-key', 'secret'));

      await unmount(tester);
    });

    testWidgets('K pauses and resumes', (tester) async {
      final container = await buildContainerWithVideo();
      final album = stubVideoAlbum();
      await pumpReviewScreen(tester, container, album);

      await tester.sendKeyEvent(LogicalKeyboardKey.keyK);
      await tester.pumpAndSettle();

      expect(createdVideos.single.playOrPauseCalls, 1);

      await unmount(tester);
    });

    testWidgets('M mutes and unmutes; the button mirrors it', (tester) async {
      final container = await buildContainerWithVideo();
      final album = stubVideoAlbum();
      await pumpReviewScreen(tester, container, album);
      final video = createdVideos.single;
      expect(video.muted, isTrue, reason: 'every video lands muted (#6)');

      await tester.sendKeyEvent(LogicalKeyboardKey.keyM);
      await tester.pumpAndSettle();
      expect(video.muted, isFalse);
      expect(
        tester
            .widget<IconButton>(find.byKey(const Key('video-mute-button')))
            .icon,
        isA<Icon>().having((icon) => icon.icon, 'icon', Icons.volume_up),
      );

      await tester.tap(find.byKey(const Key('video-mute-button')));
      await tester.pumpAndSettle();
      expect(video.muted, isTrue);

      await unmount(tester);
    });

    testWidgets('L scrubs forward and J scrubs backward, clamped at zero', (
      tester,
    ) async {
      final container = await buildContainerWithVideo();
      final album = stubVideoAlbum();
      await pumpReviewScreen(tester, container, album);
      final video = createdVideos.single;

      await tester.sendKeyEvent(LogicalKeyboardKey.keyL);
      await tester.pumpAndSettle();
      expect(video.seeks.last, const Duration(seconds: 5));

      await tester.sendKeyEvent(LogicalKeyboardKey.keyJ);
      await tester.pumpAndSettle();
      expect(
        video.seeks.last,
        Duration.zero,
        reason: 'J from 5s back by 5s should clamp at zero, not go negative',
      );

      await unmount(tester);
    });

    testWidgets('dragging the scrub bar seeks to the dragged position', (
      tester,
    ) async {
      final container = await buildContainerWithVideo();
      final album = stubVideoAlbum();
      await pumpReviewScreen(tester, container, album);
      final video = createdVideos.single;

      await tester.drag(
        find.byKey(const Key('video-scrub-bar')),
        const Offset(50, 0),
      );
      await tester.pumpAndSettle();

      expect(video.seeks, isNotEmpty);

      await unmount(tester);
    });

    testWidgets(
      'on-screen scrub-back/play-pause/scrub-forward buttons mirror J/K/L',
      (tester) async {
        final container = await buildContainerWithVideo();
        final album = stubVideoAlbum();
        await pumpReviewScreen(tester, container, album);
        final video = createdVideos.single;

        await tester.tap(find.byKey(const Key('video-scrub-forward-button')));
        await tester.pumpAndSettle();
        expect(video.seeks.last, const Duration(seconds: 5));

        await tester.tap(find.byKey(const Key('video-scrub-back-button')));
        await tester.pumpAndSettle();
        expect(video.seeks.last, Duration.zero);

        await tester.tap(find.byKey(const Key('video-play-pause-button')));
        await tester.pumpAndSettle();
        expect(video.playOrPauseCalls, 1);

        await unmount(tester);
      },
    );

    testWidgets('a video Asset shows a video badge in the filmstrip', (
      tester,
    ) async {
      final container = await buildContainerWithVideo();
      final album = stubVideoAlbum(photoCount: 2);
      await pumpReviewScreen(tester, container, album);

      expect(find.byKey(const Key('video-badge')), findsOne);

      await unmount(tester);
    });

    testWidgets(
      'switching to a different video mid-drag resets the scrub bar display',
      (tester) async {
        final container = await buildContainerWithVideo();
        final album = stubVideoAlbum(videoCount: 2);
        await pumpReviewScreen(tester, container, album);

        final gesture = await tester.startGesture(
          tester.getCenter(find.byKey(const Key('video-scrub-bar'))),
        );
        await gesture.moveBy(const Offset(80, 0));
        await tester.pump();

        expect(
          find.text('00:00'),
          findsNothing,
          reason: 'dragging should have moved the displayed elapsed time off zero',
        );

        await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
        await tester.pumpAndSettle();

        expect(
          find.text('00:00'),
          findsOne,
          reason:
              "switching videos mid-drag should show the new video's own "
              'position, not the drag left over from the old one',
        );

        await gesture.up();
        await tester.pumpAndSettle();

        await unmount(tester);
      },
    );

    testWidgets('moving off a video stops its playback', (tester) async {
      final container = await buildContainerWithVideo();
      final album = stubVideoAlbum(photoCount: 1);
      await pumpReviewScreen(tester, container, album);
      final video = createdVideos.single;
      expect(video.disposed, isFalse);

      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await tester.pumpAndSettle();

      expect(video.disposed, isTrue);

      await unmount(tester);
    });
  });
}
