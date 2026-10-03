import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:immich_selector/core/db/app_database.dart';
import 'package:immich_selector/core/immich/immich_client.dart';
import 'package:immich_selector/features/accounts/accounts_providers.dart';
import 'package:immich_selector/features/review/review_screen.dart';
import 'package:immich_selector/features/sources/album_browser_screen.dart';

import '../../support/fake_keychain.dart';
import '../../support/fake_transport.dart';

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
  }) => {
    'id': id,
    'albumName': name,
    'assetCount': assetCount,
    'owner': michalUser,
    'shared': shared,
    'albumUsers': members.map((user) => {'user': user, 'role': 'editor'}).toList(),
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
      ],
    );
    addTearDown(container.dispose);
    addTearDown(() => db.close());

    transport.stubJson('/server/version', {'major': 3, 'minor': 3, 'patch': 0});
    await container.read(accountsServiceProvider).setServerUrl('https://immich.example');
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
}
