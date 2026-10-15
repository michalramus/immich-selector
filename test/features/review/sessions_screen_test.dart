import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:immich_selector/core/cache/cache_providers.dart';
import 'package:immich_selector/core/db/app_database.dart';
import 'package:immich_selector/core/immich/immich_client.dart';
import 'package:immich_selector/features/accounts/accounts_providers.dart';
import 'package:immich_selector/features/review/review_screen.dart';
import 'package:immich_selector/features/review/sessions_providers.dart';
import 'package:immich_selector/features/review/sessions_screen.dart';
import 'package:immich_selector/features/sources/album.dart';
import 'package:immich_selector/features/sources/source.dart';

import '../../support/fake_keychain.dart';
import '../../support/fake_transport.dart';
import '../../support/in_memory_image_cache.dart';

const _onePixelPng = <int>[
  0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, //
  0x00, 0x00, 0x00, 0x0D, 0x49, 0x48, 0x44, 0x52,
  0x00, 0x00, 0x00, 0x01, 0x00, 0x00, 0x00, 0x01,
  0x08, 0x06, 0x00, 0x00, 0x00, 0x1F, 0x15, 0xC4,
  0x89, 0x00, 0x00, 0x00, 0x0A, 0x49, 0x44, 0x41,
  0x54, 0x78, 0x9C, 0x63, 0x00, 0x01, 0x00, 0x00,
  0x05, 0x00, 0x01, 0x0D, 0x0A, 0x2D, 0xB4, 0x00,
  0x00, 0x00, 0x00, 0x49, 0x45, 0x4E, 0x44, 0xAE,
  0x42, 0x60, 0x82,
];

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late FakeTransport transport;
  late AppDatabase db;
  late ProviderContainer container;

  const owner = Owner(
    id: 'user-michal',
    displayName: 'Michal',
    assetCount: 0,
    hasAccount: true,
  );

  Album album(String id, {int assetCount = 2}) => Album(
    id: id,
    name: 'Album $id',
    assetCount: assetCount,
    createdAt: DateTime(2024),
    updatedAt: DateTime(2024),
    viewingAccountId: 'user-michal',
    owners: const [owner],
  );

  void stubAlbumAssets(String albumId, int count) {
    transport.stubJson('/search/metadata', {
      'assets': {
        'items': [
          for (var i = 0; i < count; i++)
            {
              'id': '$albumId-asset-$i',
              'ownerId': 'user-michal',
              'originalFileName': '$albumId-asset-$i.jpg',
              'fileCreatedAt': DateTime(2024, 1, i + 1).toIso8601String(),
              'type': 'IMAGE',
            },
        ],
        'count': count,
        'total': count,
        'nextCursor': null,
      },
      'albums': {'items': <Object?>[], 'count': 0, 'total': 0},
    });
    for (var i = 0; i < count; i++) {
      transport.stubBytes('/assets/$albumId-asset-$i/thumbnail', _onePixelPng);
    }
  }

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
    addTearDown(() => db.close());
    addTearDown(container.dispose);

    transport.stubJson('/server/version', {'major': 3, 'minor': 3, 'patch': 0});
    await container
        .read(accountsServiceProvider)
        .setServerUrl('https://immich.example');
    transport.stubJson('/users/me', {
      'id': 'user-michal',
      'name': 'Michal',
      'email': 'michal@example.com',
    });
    await container.read(accountsServiceProvider).addAccount('secret');
  });

  Future<void> pumpSessionsScreen(WidgetTester tester) async {
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(home: SessionsScreen()),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('shows an empty state when nothing is open', (tester) async {
    await pumpSessionsScreen(tester);

    expect(find.byKey(const Key('no-open-sessions')), findsOne);
  });

  testWidgets('lists an open Session with its progress', (tester) async {
    final source = AlbumSource(album('album-1'));
    await container.read(sessionsServiceProvider).sync(source, {'a', 'b', 'c'});
    await db.setKept('a', true);
    await db.markReviewed('b');

    await pumpSessionsScreen(tester);

    expect(find.text('Album album-1'), findsOne);
    expect(
      find.textContaining('Keep 1 · Discard 1 · Unreviewed 1 (of 3)'),
      findsOne,
    );
  });

  testWidgets('excludes an executed Session', (tester) async {
    final source = AlbumSource(album('album-1'));
    await container.read(sessionsServiceProvider).sync(source, {'a'});
    await db.markExecuted(source.executionKey, DateTime(2026, 1, 1));

    await pumpSessionsScreen(tester);

    expect(find.byKey(const Key('no-open-sessions')), findsOne);
  });

  testWidgets('tapping a Session resumes it in the Review screen', (
    tester,
  ) async {
    stubAlbumAssets('album-1', 2);
    final source = AlbumSource(album('album-1'));
    await container.read(sessionsServiceProvider).sync(source, {
      'album-1-asset-0',
      'album-1-asset-1',
    });

    await pumpSessionsScreen(tester);
    await tester.tap(find.text('Album album-1'));
    await tester.pumpAndSettle();

    expect(find.byType(ReviewScreen), findsOne);

    // Settle the pending Dwell timer and marksProvider's watch-stream
    // teardown before the test ends, same as review_screen_test.dart's
    // `unmount` helper.
    await tester.pump(const Duration(milliseconds: 300));
  });

  testWidgets(
    'abandoning asks for confirmation, then removes the Session and its marks',
    (tester) async {
      final source = AlbumSource(album('album-1'));
      await container.read(sessionsServiceProvider).sync(source, {'a'});
      await db.setKept('a', true);

      await pumpSessionsScreen(tester);
      await tester.tap(find.byKey(const Key('abandon-session-button')));
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('abandon-session-confirm-dialog')), findsOne);

      await tester.tap(find.byKey(const Key('abandon-session-confirm-button')));
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('no-open-sessions')), findsOne);
      expect(await db.marksFor({'a'}), isEmpty);
    },
  );

  testWidgets('cancelling the abandon dialog leaves the Session untouched', (
    tester,
  ) async {
    final source = AlbumSource(album('album-1'));
    await container.read(sessionsServiceProvider).sync(source, {'a'});

    await pumpSessionsScreen(tester);
    await tester.tap(find.byKey(const Key('abandon-session-button')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();

    expect(find.text('Album album-1'), findsOne);
  });
}
