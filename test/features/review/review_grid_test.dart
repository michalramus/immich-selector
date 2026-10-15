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
import 'package:immich_selector/features/review/review_screen.dart';
import 'package:immich_selector/features/review/review_session_controller.dart';
import 'package:immich_selector/features/review/video_playback.dart';
import 'package:immich_selector/features/review/video_providers.dart';
import 'package:immich_selector/features/sources/album.dart';
import 'package:immich_selector/features/sources/source.dart';

import '../../support/fake_keychain.dart';
import '../../support/fake_transport.dart';
import '../../support/fake_video_playback.dart';
import '../../support/in_memory_image_cache.dart';

/// A minimal valid 1x1 transparent PNG — see review_screen_test.dart's own
/// copy of this constant for why.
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

  Map<String, Object?> assetJson(int index, {String type = 'IMAGE'}) => {
    'id': 'asset-$index',
    'ownerId': 'user-michal',
    'originalFileName': 'asset-$index.jpg',
    'fileCreatedAt': DateTime(2024, 1, index + 1).toIso8601String(),
    'type': type,
  };

  Album stubAlbum(
    int count, {
    String albumId = 'album-1',
    List<Map<String, Object?>>? items,
  }) {
    transport.stubJson('/search/metadata', {
      'assets': {
        'items': items ?? List.generate(count, assetJson),
        'count': count,
        'total': count,
        'nextCursor': null,
      },
      'albums': {'items': <Object?>[], 'count': 0, 'total': 0},
    });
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
    // Order matters: container.dispose() must run before db.close() — see
    // review_screen_test.dart's own copy of this note.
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

  /// See review_screen_test.dart's own copy for why both of these matter.
  Future<void> unmount(WidgetTester tester) async {
    await tester.pump(dwellDuration);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
  }

  String countsText(WidgetTester tester) =>
      tester.widget<Text>(find.byKey(const Key('review-counts'))).data!;

  String selectionCountText(WidgetTester tester) =>
      tester.widget<Text>(find.byKey(const Key('selection-count'))).data!;

  Future<void> pressKey(WidgetTester tester, LogicalKeyboardKey key) async {
    await tester.sendKeyEvent(key);
    await tester.pumpAndSettle();
  }

  Future<void> pressShift(WidgetTester tester, LogicalKeyboardKey key) async {
    await tester.sendKeyDownEvent(LogicalKeyboardKey.shift);
    await tester.sendKeyEvent(key);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.shift);
    await tester.pumpAndSettle();
  }

  Future<void> cmdClickAt(WidgetTester tester, Offset position) async {
    await tester.sendKeyDownEvent(LogicalKeyboardKey.meta);
    await tester.tapAt(position);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.meta);
    await tester.pumpAndSettle();
  }

  Future<void> shiftClickAt(WidgetTester tester, Offset position) async {
    await tester.sendKeyDownEvent(LogicalKeyboardKey.shift);
    await tester.tapAt(position);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.shift);
    await tester.pumpAndSettle();
  }

  /// The grid's own tile size (`_ReviewGridState._targetTileExtent`); the
  /// default test surface is 800 wide, so this always yields 5 columns.
  const tileExtent = 160.0;

  /// The centre of tile [index]'s cell, in global coordinates — [topLeft] is
  /// the grid's own top-left, from `tester.getTopLeft(find.byType(GridView))`.
  Offset tileCentre(Offset topLeft, int index, int columnCount) {
    final row = index ~/ columnCount;
    final col = index % columnCount;
    return topLeft +
        Offset(
          col * tileExtent + tileExtent / 2,
          row * tileExtent + tileExtent / 2,
        );
  }

  testWidgets(
    'G toggles between viewer and grid, keeping current and selection',
    (tester) async {
      final container = await buildContainer();
      final album = stubAlbum(3);
      await pumpReviewScreen(tester, container, album);

      await pressShift(tester, LogicalKeyboardKey.arrowRight);
      expect(selectionCountText(tester), '2 selected');
      expect(
        find.text('asset-1.jpg'),
        findsOne,
        reason: 'current is now asset-1',
      );

      await pressKey(tester, LogicalKeyboardKey.keyG);
      expect(find.byType(GridView), findsOne);
      expect(
        find.text('asset-1.jpg'),
        findsNothing,
        reason: 'metadata is viewer-only',
      );
      expect(
        selectionCountText(tester),
        '2 selected',
        reason: 'selection survives the switch',
      );

      await pressKey(tester, LogicalKeyboardKey.keyG);
      expect(find.byType(GridView), findsNothing);
      expect(
        find.text('asset-1.jpg'),
        findsOne,
        reason: 'current position survives the switch',
      );
      expect(selectionCountText(tester), '2 selected');

      await unmount(tester);
    },
  );

  testWidgets(
    'the AppBar grid-toggle button mirrors G, and its icon tracks the mode',
    (tester) async {
      final container = await buildContainer();
      final album = stubAlbum(3);
      await pumpReviewScreen(tester, container, album);

      final toggleButton = find.byKey(const Key('toggle-view-mode-button'));
      expect(toggleButton, findsOne);
      expect(find.byIcon(Icons.grid_view_outlined), findsOne);
      expect(find.byType(GridView), findsNothing);

      await tester.tap(toggleButton);
      await tester.pumpAndSettle();
      expect(
        find.byType(GridView),
        findsOne,
        reason: 'the button switches views just like G',
      );
      expect(find.byIcon(Icons.grid_view), findsOne);

      await pressKey(tester, LogicalKeyboardKey.keyG);
      expect(
        find.byType(GridView),
        findsNothing,
        reason: 'G and the button drive the same state',
      );
      expect(find.byIcon(Icons.grid_view_outlined), findsOne);

      await unmount(tester);
    },
  );

  testWidgets('shift+Right extends the selection and updates the count', (
    tester,
  ) async {
    final container = await buildContainer();
    final album = stubAlbum(5);
    await pumpReviewScreen(tester, container, album);
    expect(selectionCountText(tester), '1 selected');

    await pressShift(tester, LogicalKeyboardKey.arrowRight);
    await pressShift(tester, LogicalKeyboardKey.arrowRight);

    expect(selectionCountText(tester), '3 selected');

    await unmount(tester);
  });

  testWidgets('cmd+click adds then removes a tile from the selection', (
    tester,
  ) async {
    final container = await buildContainer();
    final album = stubAlbum(5);
    await pumpReviewScreen(tester, container, album);
    await pressKey(tester, LogicalKeyboardKey.keyG);

    final topLeft = tester.getTopLeft(find.byType(GridView));
    final tile2 = tileCentre(topLeft, 2, 5);

    await cmdClickAt(tester, tile2);
    expect(
      selectionCountText(tester),
      '2 selected',
      reason: 'asset-0 plus the cmd-clicked tile',
    );

    await cmdClickAt(tester, tile2);
    expect(
      selectionCountText(tester),
      '1 selected',
      reason: 'toggled back off',
    );

    await unmount(tester);
  });

  testWidgets('shift+click extends the selection as a range, from the anchor', (
    tester,
  ) async {
    final container = await buildContainer();
    final album = stubAlbum(5);
    await pumpReviewScreen(tester, container, album);
    await pressKey(tester, LogicalKeyboardKey.keyG);

    final topLeft = tester.getTopLeft(find.byType(GridView));

    await shiftClickAt(tester, tileCentre(topLeft, 3, 5));
    expect(
      selectionCountText(tester),
      '4 selected',
      reason: 'range from the anchor (asset-0) through tile 3',
    );

    // A second shift+click re-extends from the SAME anchor, same as
    // shift+arrow — it doesn't chain off wherever the last shift+click left
    // off.
    await shiftClickAt(tester, tileCentre(topLeft, 1, 5));
    expect(selectionCountText(tester), '2 selected');

    await unmount(tester);
  });

  /// The filmstrip's own tile size (`_FilmstripState._tileExtent`); the
  /// filmstrip shows the Review Set from its start when every entry fits in
  /// the window (radius 15), so tile index == absolute index here.
  const filmstripTileExtent = 104.0;

  Offset filmstripTileCentre(Offset topLeft, int index) =>
      topLeft +
      Offset(index * filmstripTileExtent + filmstripTileExtent / 2, 48);

  testWidgets('cmd+click toggles a filmstrip tile into the selection', (
    tester,
  ) async {
    final container = await buildContainer();
    final album = stubAlbum(5);
    await pumpReviewScreen(tester, container, album);

    final topLeft = tester.getTopLeft(find.byType(ListView));

    await cmdClickAt(tester, filmstripTileCentre(topLeft, 2));
    expect(
      selectionCountText(tester),
      '2 selected',
      reason: 'asset-0 plus the cmd-clicked tile',
    );

    await cmdClickAt(tester, filmstripTileCentre(topLeft, 2));
    expect(
      selectionCountText(tester),
      '1 selected',
      reason: 'toggled back off',
    );

    await unmount(tester);
  });

  testWidgets('shift+click extends the selection as a range in the filmstrip', (
    tester,
  ) async {
    final container = await buildContainer();
    final album = stubAlbum(5);
    await pumpReviewScreen(tester, container, album);

    final topLeft = tester.getTopLeft(find.byType(ListView));

    await shiftClickAt(tester, filmstripTileCentre(topLeft, 3));
    expect(selectionCountText(tester), '4 selected');

    await unmount(tester);
  });

  testWidgets('right-click selects an unselected tile, then acts on it', (
    tester,
  ) async {
    final container = await buildContainer();
    final album = stubAlbum(5);
    await pumpReviewScreen(tester, container, album);
    await pressKey(tester, LogicalKeyboardKey.keyG);

    final topLeft = tester.getTopLeft(find.byType(GridView));
    final tile2 = tileCentre(topLeft, 2, 5);

    await tester.tapAt(
      tile2,
      buttons: kSecondaryButton,
      kind: PointerDeviceKind.mouse,
    );
    await tester.pumpAndSettle();
    expect(
      selectionCountText(tester),
      '1 selected',
      reason: 'right-clicking an unselected tile selects just it',
    );

    await tester.tap(find.text('Toggle Keep (Space)'));
    await tester.pumpAndSettle();
    expect(countsText(tester), 'Keep 1 · Discard 1 · Unreviewed 3');

    await unmount(tester);
  });

  testWidgets('cmd+A selects the whole Review Set', (tester) async {
    final container = await buildContainer();
    final album = stubAlbum(7);
    await pumpReviewScreen(tester, container, album);

    await tester.sendKeyDownEvent(LogicalKeyboardKey.meta);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyA);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.meta);
    await tester.pumpAndSettle();

    expect(selectionCountText(tester), '7 selected');

    await unmount(tester);
  });

  testWidgets(
    'R marks a selection Reviewed without Keep; shift+R resets it fully',
    (tester) async {
      final container = await buildContainer();
      final album = stubAlbum(3);
      await pumpReviewScreen(tester, container, album);
      await pressShift(tester, LogicalKeyboardKey.arrowRight); // selects {0, 1}

      await pressKey(tester, LogicalKeyboardKey.keyR);
      expect(countsText(tester), 'Keep 0 · Discard 2 · Unreviewed 1');

      await pressShift(tester, LogicalKeyboardKey.keyR);
      expect(countsText(tester), 'Keep 0 · Discard 0 · Unreviewed 3');

      await unmount(tester);
    },
  );

  testWidgets('a rubber-band drag selects every tile it touches', (
    tester,
  ) async {
    final container = await buildContainer();
    final album = stubAlbum(10); // 5 columns -> two full rows
    await pumpReviewScreen(tester, container, album);
    await pressKey(tester, LogicalKeyboardKey.keyG);

    final topLeft = tester.getTopLeft(find.byType(GridView));
    final start = topLeft + const Offset(1 * tileExtent + 10, 10);
    final end =
        topLeft +
        const Offset(3 * tileExtent + tileExtent - 10, tileExtent - 10);

    final gesture = await tester.startGesture(start);
    await tester.pump();
    await gesture.moveTo(end);
    await tester.pump();
    await gesture.up();
    await tester.pumpAndSettle();

    expect(
      selectionCountText(tester),
      '3 selected',
      reason: 'row 0, columns 1 through 3',
    );

    await unmount(tester);
  });

  testWidgets(
    'the filmstrip highlights every selected entry, not just current',
    (tester) async {
      final container = await buildContainer();
      final album = stubAlbum(5);
      await pumpReviewScreen(tester, container, album);

      await pressShift(tester, LogicalKeyboardKey.arrowRight);
      await pressShift(tester, LogicalKeyboardKey.arrowRight);
      expect(selectionCountText(tester), '3 selected');

      expect(
        find.byKey(const Key('filmstrip-tile-selected')),
        findsNWidgets(3),
        reason: 'all three selected entries should be highlighted, not just current',
      );

      await unmount(tester);
    },
  );

  testWidgets(
    'a rubber-band drag "backwards" lands current where it was released',
    (tester) async {
      final container = await buildContainer();
      final album = stubAlbum(10); // 5 columns -> two full rows
      await pumpReviewScreen(tester, container, album);
      await pressKey(tester, LogicalKeyboardKey.keyG);

      final topLeft = tester.getTopLeft(find.byType(GridView));
      // Drag from tile 8 (row 1, col 3) up to tile 1 (row 0, col 1) — the drag
      // rectangle's bottom-right corner is tile 8 regardless of direction, so
      // "current" must come from the actual release point, not that corner.
      final gesture = await tester.startGesture(tileCentre(topLeft, 8, 5));
      await tester.pump();
      await gesture.moveTo(tileCentre(topLeft, 1, 5));
      await tester.pump();
      await gesture.up();
      await tester.pumpAndSettle();

      await pressKey(tester, LogicalKeyboardKey.keyG); // back to the viewer
      expect(
        find.text('asset-1.jpg'),
        findsOne,
        reason: 'current should be where the drag was released, not its start',
      );

      await unmount(tester);
    },
  );

  testWidgets('a video Asset shows a video badge in the grid too (#6)', (
    tester,
  ) async {
    // The viewer mounts first (toggling to the grid is the next thing this
    // test does), and asset-0 is a video — it would try to build a real
    // media_kit Player, which flutter test cannot (ADR-0007), without this.
    final container = await buildContainer(
      videoPlaybackFactory: FakeVideoPlayback.new,
    );
    final album = stubAlbum(
      3,
      items: [
        assetJson(0, type: 'VIDEO'),
        assetJson(1),
        assetJson(2),
      ],
    );
    await pumpReviewScreen(tester, container, album);
    await pressKey(tester, LogicalKeyboardKey.keyG);

    expect(find.byKey(const Key('video-badge')), findsOne);

    await unmount(tester);
  });
}
