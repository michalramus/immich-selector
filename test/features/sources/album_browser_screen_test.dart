import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:immich_selector/core/cache/cache_providers.dart';
import 'package:immich_selector/core/cache/disk_image_cache.dart';
import 'package:immich_selector/core/db/app_database.dart';
import 'package:immich_selector/core/immich/immich_client.dart';
import 'package:immich_selector/features/accounts/accounts_providers.dart';
import 'package:immich_selector/features/review/review_screen.dart';
import 'package:immich_selector/features/sources/album_browser_screen.dart';

import '../../support/fake_keychain.dart';
import '../../support/fake_transport.dart';

/// A minimal valid 1x1 transparent PNG, so `Image.memory` decodes cleanly.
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

/// Stands in for the real disk cache. `DiskImageCache` does genuine file
/// I/O, which `pumpAndSettle` never drains on its own - `testWidgets` runs
/// inside a fake-async zone that only advances timers and microtasks, not
/// real OS-backed async gaps. Real-disk correctness is already proven in
/// `disk_image_cache_test.dart`; this screen's tests just need *a* cache.
class _InMemoryImageCache extends DiskImageCache {
  _InMemoryImageCache()
    : super(directory: Directory.systemTemp, budgetBytes: 0);

  final Map<String, List<int>> _store = {};

  @override
  Future<List<int>> getOrFetch(
    String key,
    Future<List<int>> Function() fetch,
  ) async => _store[key] ??= await fetch();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late AppDatabase db;
  late FakeTransport transport;

  const michalUser = {
    'id': 'user-michal',
    'name': 'Michal',
    'email': 'michal@example.com',
  };

  Map<String, Object?> albumJson({
    required String id,
    required String name,
    required int assetCount,
    required bool shared,
    required List<Map<String, Object?>> members,
    String? thumbnailAssetId,
    DateTime? createdAt,
    DateTime? updatedAt,
    DateTime? startDate,
    DateTime? endDate,
  }) => {
    'id': id,
    'albumName': name,
    'assetCount': assetCount,
    'owner': michalUser,
    'shared': shared,
    'albumUsers': members
        .map((user) => {'user': user, 'role': 'editor'})
        .toList(),
    'albumThumbnailAssetId': thumbnailAssetId,
    'createdAt': (createdAt ?? DateTime(2024)).toIso8601String(),
    'updatedAt': (updatedAt ?? DateTime(2024)).toIso8601String(),
    'startDate': ?startDate?.toIso8601String(),
    'endDate': ?endDate?.toIso8601String(),
  };

  /// Sets up a fresh Account + server, returning the Riverpod container the
  /// test wires the screen to — each test stubs `/albums` (and any detail
  /// endpoint) on [transport] before pumping.
  Future<ProviderContainer> setUpAccount() async {
    db = AppDatabase(NativeDatabase.memory());
    transport = FakeTransport();
    FakeKeychain.install();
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

    transport.stubJson('/server/version', {'major': 3, 'minor': 3, 'patch': 0});
    await container
        .read(accountsServiceProvider)
        .setServerUrl('https://immich.example');
    transport.stubJson('/users/me', michalUser);
    await container.read(accountsServiceProvider).addAccount('secret');
    return container;
  }

  Future<void> pumpBrowser(
    WidgetTester tester,
    ProviderContainer container,
  ) async {
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(home: AlbumBrowserScreen()),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('shows an Album\'s thumbnail when it has one', (tester) async {
    final container = await setUpAccount();
    transport.stubJson('/albums', [
      albumJson(
        id: 'album-1',
        name: 'Just Me',
        assetCount: 5,
        shared: false,
        members: [michalUser],
        thumbnailAssetId: 'asset-thumb',
      ),
    ]);
    transport.stubBytes('/assets/asset-thumb/thumbnail', _onePixelPng);

    await pumpBrowser(tester, container);

    expect(find.byType(Image), findsOne);
  });

  testWidgets('shows a placeholder for an Album with no thumbnail', (
    tester,
  ) async {
    final container = await setUpAccount();
    transport.stubJson('/albums', [
      albumJson(
        id: 'album-1',
        name: 'Empty Album',
        assetCount: 0,
        shared: false,
        members: [michalUser],
      ),
    ]);

    await pumpBrowser(tester, container);

    expect(find.byType(Image), findsNothing);
    expect(find.byIcon(Icons.photo_album_outlined), findsOne);
  });

  testWidgets('an Album with every Owner configured shows no warning', (
    tester,
  ) async {
    final container = await setUpAccount();
    transport.stubJson('/albums', [
      albumJson(
        id: 'album-1',
        name: 'Just Me',
        assetCount: 5,
        shared: false,
        members: [michalUser],
      ),
    ]);

    await pumpBrowser(tester, container);

    expect(find.text('Just Me'), findsOne);
    expect(find.byKey(const Key('locked-owner-warning')), findsNothing);
  });

  testWidgets('an Album with a locked Owner shows a visible warning', (
    tester,
  ) async {
    final container = await setUpAccount();
    const lockedUser = {
      'id': 'user-locked',
      'name': 'Family Member',
      'email': 'family@example.com',
    };
    final shared = albumJson(
      id: 'album-2',
      name: 'Reunion',
      assetCount: 10,
      shared: true,
      members: [michalUser, lockedUser],
    );
    transport.stubJson('/albums', [shared]);
    transport.stubJson('/albums/album-2', {
      ...shared,
      'contributorCounts': [
        {'userId': 'user-michal', 'assetCount': 4},
        {'userId': 'user-locked', 'assetCount': 6},
      ],
    });

    await pumpBrowser(tester, container);

    expect(find.byKey(const Key('locked-owner-warning')), findsOne);
    expect(find.textContaining('Family Member'), findsWidgets);
  });

  testWidgets('starting a Review pushes the Review screen', (tester) async {
    final container = await setUpAccount();
    transport.stubJson('/albums', [
      albumJson(
        id: 'album-1',
        name: 'Just Me',
        assetCount: 0,
        shared: false,
        members: [michalUser],
      ),
    ]);
    transport.stubJson('/albums/album-1', {
      'id': 'album-1',
      'albumName': 'Just Me',
      'assetCount': 0,
      'owner': michalUser,
      'shared': false,
      'albumUsers': [
        {'user': michalUser, 'role': 'editor'},
      ],
      'assets': <Object>[],
    });

    await pumpBrowser(tester, container);

    await tester.tap(find.widgetWithText(FilledButton, 'Start Review'));
    await tester.pumpAndSettle();

    expect(find.byType(ReviewScreen), findsOne);
  });

  testWidgets('search filters Albums by name, close restores the full list', (
    tester,
  ) async {
    final container = await setUpAccount();
    transport.stubJson('/albums', [
      albumJson(
        id: 'album-1',
        name: 'Summer Trip',
        assetCount: 5,
        shared: false,
        members: [michalUser],
      ),
      albumJson(
        id: 'album-2',
        name: 'Family Reunion',
        assetCount: 10,
        shared: false,
        members: [michalUser],
      ),
    ]);

    await pumpBrowser(tester, container);
    expect(find.text('Summer Trip'), findsOne);
    expect(find.text('Family Reunion'), findsOne);

    await tester.tap(find.byKey(const Key('album-search-open')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('album-search-field')), 'reun');
    await tester.pumpAndSettle();

    expect(find.text('Summer Trip'), findsNothing);
    expect(find.text('Family Reunion'), findsOne);

    await tester.tap(find.byKey(const Key('album-search-close')));
    await tester.pumpAndSettle();

    expect(find.text('Summer Trip'), findsOne);
    expect(find.text('Family Reunion'), findsOne);
  });

  testWidgets('a search with no matches says so', (tester) async {
    final container = await setUpAccount();
    transport.stubJson('/albums', [
      albumJson(
        id: 'album-1',
        name: 'Summer Trip',
        assetCount: 5,
        shared: false,
        members: [michalUser],
      ),
    ]);

    await pumpBrowser(tester, container);
    await tester.tap(find.byKey(const Key('album-search-open')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const Key('album-search-field')),
      'nothing matches this',
    );
    await tester.pumpAndSettle();

    expect(find.text('Summer Trip'), findsNothing);
    expect(find.textContaining('No Albums match'), findsOne);
  });

  group('sort and group', () {
    /// The default sort (most recent photo, desc) and default group (year,
    /// desc) both key off `endDate`, so distinct [endDate]s double as a
    /// control for every other sort/group option under test too.
    List<Map<String, Object?>> albumsFor2021And2023() => [
      albumJson(
        id: 'album-2021',
        name: 'Zebra',
        assetCount: 1,
        shared: false,
        members: [michalUser],
        endDate: DateTime(2021, 6, 1),
      ),
      albumJson(
        id: 'album-2023',
        name: 'Alpha',
        assetCount: 10,
        shared: false,
        members: [michalUser],
        endDate: DateTime(2023, 6, 1),
      ),
    ];

    testWidgets('defaults to grouping by year, most recent first', (
      tester,
    ) async {
      final container = await setUpAccount();
      transport.stubJson('/albums', albumsFor2021And2023());

      await pumpBrowser(tester, container);

      expect(find.text('2023'), findsOne);
      expect(find.text('2021'), findsOne);
      final y2023 = tester.getTopLeft(find.text('2023'));
      final y2021 = tester.getTopLeft(find.text('2021'));
      expect(y2023.dy, lessThan(y2021.dy), reason: '2023 (more recent) first');
    });

    testWidgets('sorting by Title switches to alphabetical order', (
      tester,
    ) async {
      final container = await setUpAccount();
      transport.stubJson('/albums', albumsFor2021And2023());

      await pumpBrowser(tester, container);
      await tester.tap(find.byKey(const Key('album-sort-menu')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Title'), warnIfMissed: false);
      await tester.pumpAndSettle();

      // Title's default order is ascending: Alpha before Zebra.
      final alpha = tester.getTopLeft(find.text('Alpha'));
      final zebra = tester.getTopLeft(find.text('Zebra'));
      expect(alpha.dy, lessThan(zebra.dy));
    });

    testWidgets('grouping by owner shows an owner-named section', (
      tester,
    ) async {
      final container = await setUpAccount();
      transport.stubJson('/albums', albumsFor2021And2023());

      await pumpBrowser(tester, container);
      await tester.tap(find.byKey(const Key('album-group-menu')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Group by owner'), warnIfMissed: false);
      await tester.pumpAndSettle();

      expect(find.text('Michal'), findsOne);
      expect(find.text('2023'), findsNothing);
    });

    testWidgets('choosing no grouping shows one flat list', (tester) async {
      final container = await setUpAccount();
      transport.stubJson('/albums', albumsFor2021And2023());

      await pumpBrowser(tester, container);
      await tester.tap(find.byKey(const Key('album-group-menu')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('No grouping'), warnIfMissed: false);
      await tester.pumpAndSettle();

      expect(find.text('2023'), findsNothing);
      expect(find.text('2021'), findsNothing);
      expect(find.text('Zebra'), findsOne);
      expect(find.text('Alpha'), findsOne);
    });

    testWidgets(
      'Year grouping falls back to none while sorted by a date that disables it',
      (tester) async {
        final container = await setUpAccount();
        transport.stubJson('/albums', albumsFor2021And2023());

        await pumpBrowser(tester, container);
        await tester.tap(find.byKey(const Key('album-sort-menu')));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Date created'), warnIfMissed: false);
        await tester.pumpAndSettle();

        // Falls back to no grouping while Year is disabled, without losing
        // the Reviewer's actual choice of Year - see album_sort_test.dart for
        // AlbumGroupBy.isDisabledFor and the re-enabling behaviour directly.
        expect(find.text('2023'), findsNothing);
        expect(find.text('2021'), findsNothing);
      },
    );
  });
}
