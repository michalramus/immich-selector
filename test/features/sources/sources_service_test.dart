import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:immich_selector/core/db/app_database.dart';
import 'package:immich_selector/core/immich/immich_client.dart';
import 'package:immich_selector/features/accounts/accounts_service.dart';
import 'package:immich_selector/features/accounts/api_key_store.dart';
import 'package:immich_selector/features/sources/album.dart';
import 'package:immich_selector/features/sources/sources_service.dart';

import '../../support/fake_keychain.dart';
import '../../support/fake_transport.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late AppDatabase db;
  late FakeTransport transport;
  late AccountsService accountsService;
  late SourcesService service;

  const supportedServer = {'major': 3, 'minor': 3, 'patch': 0};
  const michalUser = {
    'id': 'user-michal',
    'name': 'Michal',
    'email': 'michal@example.com',
  };
  const partnerUser = {
    'id': 'user-partner',
    'name': 'Partner',
    'email': 'partner@example.com',
  };

  Map<String, Object?> albumJson({
    required String id,
    required String name,
    required int assetCount,
    required Map<String, Object?> owner,
    required bool shared,
    required List<Map<String, Object?>> members,
  }) => {
    'id': id,
    'albumName': name,
    'assetCount': assetCount,
    'owner': owner,
    'shared': shared,
    'albumUsers': members
        .map((user) => {'user': user, 'role': 'editor'})
        .toList(),
    'createdAt': DateTime(2024).toIso8601String(),
    'updatedAt': DateTime(2024).toIso8601String(),
  };

  setUp(() async {
    db = AppDatabase(NativeDatabase.memory());
    transport = FakeTransport();
    FakeKeychain.install();
    accountsService = AccountsService(
      database: db,
      keyStore: ApiKeyStore(),
      clientFactory: (baseUrl) =>
          ImmichClient(baseUrl: baseUrl, transport: transport),
    );
    service = SourcesService(
      accountsService: accountsService,
      clientFactory: (baseUrl) =>
          ImmichClient(baseUrl: baseUrl, transport: transport),
    );

    transport.stubJson('/server/version', supportedServer);
    await accountsService.setServerUrl('https://immich.example');
  });
  tearDown(() => db.close());

  Future<void> addMichal() async {
    transport.stubJson('/users/me', michalUser);
    await accountsService.addAccount('secret-michal');
  }

  Future<void> addPartner() async {
    transport.stubJson('/users/me', partnerUser);
    await accountsService.addAccount('secret-partner');
  }

  test('no configured Accounts means no Albums', () async {
    expect(await service.listAlbums(), isEmpty);
  });

  test(
    'an Album seen by two Accounts is kept once, attributed to the first',
    () async {
      await addMichal();
      await addPartner();

      final shared = albumJson(
        id: 'album-1',
        name: 'Family Trip',
        assetCount: 5,
        owner: michalUser,
        shared: true,
        members: [michalUser, partnerUser],
      );
      transport.stubJsonSequence('/albums', [
        [shared],
        [shared],
      ]);
      transport.stubJson('/albums/album-1', {
        ...shared,
        'contributorCounts': [
          {'userId': 'user-michal', 'assetCount': 3},
          {'userId': 'user-partner', 'assetCount': 2},
        ],
      });

      final albums = await service.listAlbums();

      expect(albums, hasLength(1));
      final album = albums.single;
      expect(album.viewingAccountId, 'user-michal');
      expect(album.hasLockedOwner, isFalse);
      expect(album.owners, [
        const AlbumOwner(
          id: 'user-michal',
          displayName: 'Michal',
          assetCount: 3,
          hasAccount: true,
        ),
        const AlbumOwner(
          id: 'user-partner',
          displayName: 'Partner',
          assetCount: 2,
          hasAccount: true,
        ),
      ]);

      final detailRequest = transport.requests.firstWhere(
        (r) => r.path == '/albums/album-1',
      );
      expect(
        detailRequest.headers['x-api-key'],
        'secret-michal',
        reason: 'the first Account to see the Album serves the rest of it',
      );
    },
  );

  test(
    'an Album only the second Account can see still appears, attributed to it',
    () async {
      await addMichal();
      await addPartner();

      final partnerOnly = albumJson(
        id: 'album-2',
        name: "Partner's Solo Trip",
        assetCount: 10,
        owner: partnerUser,
        shared: false,
        members: [partnerUser],
      );
      transport.stubJsonSequence('/albums', [
        <Object>[],
        [partnerOnly],
      ]);

      final albums = await service.listAlbums();

      expect(albums, hasLength(1));
      final album = albums.single;
      expect(album.viewingAccountId, 'user-partner');
      expect(album.owners, [
        const AlbumOwner(
          id: 'user-partner',
          displayName: 'Partner',
          assetCount: 10,
          hasAccount: true,
        ),
      ]);
      expect(
        transport.requests.any((r) => r.path == '/albums/album-2'),
        isFalse,
        reason: 'a non-shared Album never needs the contributor breakdown',
      );
    },
  );

  test('a locked contributor is named from the Album, not hidden', () async {
    await addMichal();
    await accountsService.rename(
      (await accountsService.accounts()).single,
      'Me',
    );

    const lockedUser = {
      'id': 'user-locked',
      'name': 'Family Member',
      'email': 'family@example.com',
    };
    final shared = albumJson(
      id: 'album-3',
      name: 'Reunion',
      assetCount: 10,
      owner: michalUser,
      shared: true,
      members: [michalUser, lockedUser],
    );
    transport.stubJson('/albums', [shared]);
    transport.stubJson('/albums/album-3', {
      ...shared,
      'contributorCounts': [
        {'userId': 'user-michal', 'assetCount': 4},
        {'userId': 'user-locked', 'assetCount': 6},
      ],
    });

    final album = (await service.listAlbums()).single;

    expect(album.hasLockedOwner, isTrue);
    expect(album.owners, [
      const AlbumOwner(
        id: 'user-michal',
        displayName: 'Me',
        assetCount: 4,
        hasAccount: true,
      ),
      const AlbumOwner(
        id: 'user-locked',
        displayName: 'Family Member',
        assetCount: 6,
        hasAccount: false,
      ),
    ]);
  });

  test(
    'the owner stays first even when contributorCounts lists it second',
    () async {
      await addMichal();
      await addPartner();

      final shared = albumJson(
        id: 'album-4',
        name: 'Family Trip',
        assetCount: 5,
        owner: michalUser,
        shared: true,
        members: [michalUser, partnerUser],
      );
      transport.stubJson('/albums', [shared]);
      transport.stubJson('/albums/album-4', {
        ...shared,
        // Partner (not the owner) listed first - the server gives no
        // ordering guarantee here.
        'contributorCounts': [
          {'userId': 'user-partner', 'assetCount': 2},
          {'userId': 'user-michal', 'assetCount': 3},
        ],
      });

      final album = (await service.listAlbums()).single;

      expect(album.owners.first.id, 'user-michal');
      expect(album.owners.map((o) => o.id), ['user-michal', 'user-partner']);
    },
  );

  test(
    'an empty contributorCounts falls back to the owner for the full count',
    () async {
      await addMichal();

      final shared = albumJson(
        id: 'album-5',
        name: 'Nobody Tracked',
        assetCount: 7,
        owner: michalUser,
        shared: true,
        members: [michalUser],
      );
      transport.stubJson('/albums', [shared]);
      transport.stubJson('/albums/album-5', {
        ...shared,
        'contributorCounts': <Object?>[],
      });

      final album = (await service.listAlbums()).single;

      expect(album.owners, [
        const AlbumOwner(
          id: 'user-michal',
          displayName: 'Michal',
          assetCount: 7,
          hasAccount: true,
        ),
      ]);
    },
  );
}
