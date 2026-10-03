import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:immich_selector/core/cache/cache_providers.dart';
import 'package:immich_selector/core/cache/disk_image_cache.dart';
import 'package:immich_selector/core/db/app_database.dart';
import 'package:immich_selector/core/immich/immich_client.dart';
import 'package:immich_selector/features/accounts/accounts_providers.dart';
import 'package:immich_selector/features/review/review_screen.dart';
import 'package:immich_selector/features/sources/album.dart';

import '../../support/fake_keychain.dart';
import '../../support/fake_transport.dart';

/// A minimal valid 1x1 transparent PNG, so `Image.memory` decodes cleanly
/// rather than reporting a decode error for every stubbed thumbnail/preview.
const _onePixelPng = <int>[
  0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 0x00, 0x00, 0x00, 0x0D,
  0x49, 0x48, 0x44, 0x52, 0x00, 0x00, 0x00, 0x01, 0x00, 0x00, 0x00, 0x01,
  0x08, 0x06, 0x00, 0x00, 0x00, 0x1F, 0x15, 0xC4, 0x89, 0x00, 0x00, 0x00,
  0x0A, 0x49, 0x44, 0x41, 0x54, 0x78, 0x9C, 0x63, 0x00, 0x01, 0x00, 0x00,
  0x05, 0x00, 0x01, 0x0D, 0x0A, 0x2D, 0xB4, 0x00, 0x00, 0x00, 0x00, 0x49,
  0x45, 0x4E, 0x44, 0xAE, 0x42, 0x60, 0x82,
];

/// Stands in for [DiskImageCache] in this screen's tests.
///
/// The real cache does genuine disk I/O, which is already proven correct in
/// `disk_image_cache_test.dart`. Driving it for real here would mean every
/// `pumpAndSettle` has to wait on a real async gap that `testWidgets`' fake
/// clock never resolves on its own — this sidesteps that entirely rather than
/// fighting `tester.runAsync` interleaving with reactive provider rebuilds.
class _InMemoryImageCache extends DiskImageCache {
  _InMemoryImageCache() : super(directory: Directory.systemTemp, budgetBytes: 0);

  final Map<String, List<int>> _store = {};

  @override
  Future<List<int>> getOrFetch(
    String key,
    Future<List<int>> Function() fetch,
  ) async => _store[key] ??= await fetch();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late FakeTransport transport;
  late AppDatabase db;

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

  Map<String, Object?> assetJson(
    int index, {
    Map<String, Object?>? stack,
    Map<String, Object?>? exifInfo,
  }) => {
    'id': 'asset-$index',
    'ownerId': 'user-michal',
    'originalFileName': 'asset-$index.jpg',
    'fileCreatedAt': DateTime(2024, 1, index + 1).toIso8601String(),
    'type': 'IMAGE',
    'stack': ?stack,
    'exifInfo': ?exifInfo,
  };

  Album stubAlbum(int count, {String albumId = 'album-1'}) {
    transport.stubJson('/albums/$albumId', {
      'id': albumId,
      'albumName': 'Test Album',
      'assetCount': count,
      'owner': michalUser,
      'shared': false,
      'albumUsers': [
        {'user': michalUser, 'role': 'editor'},
      ],
      'assets': List.generate(count, assetJson),
    });
    for (var i = 0; i < count; i++) {
      transport.stubBytes('/assets/asset-$i/thumbnail', _onePixelPng);
    }
    return Album(
      id: albumId,
      name: 'Test Album',
      assetCount: count,
      viewingAccountId: 'user-michal',
      owners: const [owner],
    );
  }

  Future<ProviderContainer> buildContainer() async {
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
          (ref) async => _InMemoryImageCache(),
        ),
      ],
    );
    addTearDown(container.dispose);
    addTearDown(() => db.close());

    transport.stubJson('/server/version', {
      'major': 3,
      'minor': 3,
      'patch': 0,
    });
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
        child: MaterialApp(home: ReviewScreen(album: album)),
      ),
    );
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
  });

  testWidgets('shows a camera label when Immich reports one', (tester) async {
    final container = await buildContainer();
    transport.stubJson('/albums/album-1', {
      'id': 'album-1',
      'albumName': 'Test Album',
      'assetCount': 1,
      'owner': michalUser,
      'shared': false,
      'albumUsers': [
        {'user': michalUser, 'role': 'editor'},
      ],
      'assets': [
        assetJson(0, exifInfo: {'make': 'Canon', 'model': 'EOS R5'}),
      ],
    });
    transport.stubBytes('/assets/asset-0/thumbnail', _onePixelPng);
    const album = Album(
      id: 'album-1',
      name: 'Test Album',
      assetCount: 1,
      viewingAccountId: 'user-michal',
      owners: [owner],
    );

    await pumpReviewScreen(tester, container, album);

    expect(find.text('Canon EOS R5'), findsOne);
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
  });

  testWidgets('a Stacked entry shows its badge', (tester) async {
    final container = await buildContainer();
    transport.stubJson('/albums/album-1', {
      'id': 'album-1',
      'albumName': 'Test Album',
      'assetCount': 1,
      'owner': michalUser,
      'shared': false,
      'albumUsers': [
        {'user': michalUser, 'role': 'editor'},
      ],
      'assets': [assetJson(0, stack: {'id': 'stack-1'})],
    });
    transport.stubJson('/stacks/stack-1', {
      'id': 'stack-1',
      'primaryAssetId': 'asset-0',
      'assets': [assetJson(0), assetJson(1)],
    });
    transport.stubBytes('/assets/asset-0/thumbnail', _onePixelPng);
    transport.stubBytes('/assets/asset-1/thumbnail', _onePixelPng);
    const album = Album(
      id: 'album-1',
      name: 'Test Album',
      assetCount: 1,
      viewingAccountId: 'user-michal',
      owners: [owner],
    );

    await pumpReviewScreen(tester, container, album);

    expect(find.byKey(const Key('stacked-badge')), findsWidgets);
  });
}
