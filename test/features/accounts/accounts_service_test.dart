import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:immich_selector/core/db/app_database.dart';
import 'package:immich_selector/core/immich/immich_client.dart';
import 'package:immich_selector/core/immich/immich_failure.dart';
import 'package:immich_selector/core/immich/server_version.dart';
import 'package:immich_selector/features/accounts/account_failure.dart';
import 'package:immich_selector/features/accounts/accounts_service.dart';
import 'package:immich_selector/features/accounts/api_key_store.dart';

import '../../support/fake_keychain.dart';
import '../../support/fake_transport.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late AppDatabase db;
  late FakeTransport transport;
  late FakeKeychain keychain;
  late AccountsService service;

  const supportedServer = {'major': 3, 'minor': 3, 'patch': 0};
  const michal = {
    'id': 'user-michal',
    'name': 'Michal',
    'email': 'michal@example.com',
  };
  const partner = {
    'id': 'user-partner',
    'name': 'Partner',
    'email': 'partner@example.com',
  };

  setUp(() {
    db = AppDatabase(NativeDatabase.memory());
    transport = FakeTransport();
    keychain = FakeKeychain.install();
    service = AccountsService(
      database: db,
      keyStore: ApiKeyStore(),
      clientFactory: (baseUrl) =>
          ImmichClient(baseUrl: baseUrl, transport: transport),
    );
  });
  tearDown(() => db.close());

  Future<void> connect() async {
    transport.stubJson('/server/version', supportedServer);
    await service.setServerUrl('https://immich.example');
  }

  group('server URL', () {
    test('is stored once the server proves new enough', () async {
      await connect();

      expect(await service.serverUrl(), 'https://immich.example/api');
    });

    test('reports the version found', () async {
      transport.stubJson('/server/version', supportedServer);

      expect(
        await service.setServerUrl('https://immich.example'),
        const ServerVersion(3, 3, 0),
      );
    });

    test('accepts what a person would actually type', () async {
      transport.stubJson('/server/version', supportedServer);

      await service.setServerUrl('  immich.example/  ');

      expect(await service.serverUrl(), 'https://immich.example/api');
    });

    test('is not stored when the server is too old', () async {
      transport.stubJson('/server/version', {
        'major': 3,
        'minor': 1,
        'patch': 0,
      });

      await expectLater(
        service.setServerUrl('https://immich.example'),
        throwsA(
          isA<ServerProblem>().having(
            (f) => f.failure,
            'failure',
            isA<ServerTooOld>(),
          ),
        ),
      );
      expect(await service.serverUrl(), isNull);
    });

    test('is not stored when the server cannot be reached', () async {
      transport.stubUnreachable();

      await expectLater(
        service.setServerUrl('https://immich.example'),
        throwsA(
          isA<ServerProblem>().having(
            (f) => f.failure,
            'failure',
            isA<ServerUnreachable>(),
          ),
        ),
      );
      expect(await service.serverUrl(), isNull);
    });

    test('can be changed later', () async {
      await connect();

      await service.setServerUrl('https://moved.example');

      expect(await service.serverUrl(), 'https://moved.example/api');
    });
  });

  group('adding an Account', () {
    test('needs a server first', () async {
      await expectLater(
        service.addAccount('secret'),
        throwsA(isA<NoServerConfigured>()),
      );
    });

    test('stores the Account Immich reports for the key', () async {
      await connect();
      transport.stubJson('/users/me', michal);

      final account = await service.addAccount('secret');

      expect(account.id, 'user-michal');
      expect(account.name, 'Michal');
      expect(account.email, 'michal@example.com');
      expect((await service.accounts()).single.id, 'user-michal');
    });

    test('puts the key in the keychain, not the database', () async {
      await connect();
      transport.stubJson('/users/me', michal);

      await service.addAccount('secret');

      expect(keychain.values.values, contains('secret'));
      expect(await service.apiKeyFor('user-michal'), 'secret');
    });

    test('validates against the server before storing anything', () async {
      await connect();
      transport.stubStatus('/users/me', 401);

      await expectLater(
        service.addAccount('wrong'),
        throwsA(isA<InvalidApiKey>()),
      );
      expect(await service.accounts(), isEmpty);
      expect(keychain.values, isEmpty);
    });

    test('sends the key as a header when validating', () async {
      await connect();
      transport.stubJson('/users/me', michal);

      await service.addAccount('  secret  ');

      expect(transport.lastRequest.path, '/users/me');
      expect(transport.lastRequest.headers['x-api-key'], 'secret');
    });

    test('an unreachable server is not a bad key', () async {
      await connect();
      transport.stubUnreachable();

      await expectLater(
        service.addAccount('secret'),
        throwsA(isA<ServerProblem>()),
      );
    });

    test('holds several Accounts at once', () async {
      await connect();
      transport.stubJson('/users/me', michal);
      await service.addAccount('secret-1');
      transport.stubJson('/users/me', partner);
      await service.addAccount('secret-2');

      expect(
        (await service.accounts()).map((a) => a.name),
        ['Michal', 'Partner'],
      );
      expect(await service.apiKeyFor('user-michal'), 'secret-1');
      expect(await service.apiKeyFor('user-partner'), 'secret-2');
    });
  });

  group('a rejected key means different things', () {
    test('rejected while adding: the key is invalid', () async {
      await connect();
      transport.stubStatus('/users/me', 401);

      await expectLater(
        service.addAccount('wrong'),
        throwsA(
          isA<InvalidApiKey>().having(
            (f) => f.message,
            'message',
            contains('copied'),
          ),
        ),
      );
    });

    test('rejected after adding: the key was revoked', () async {
      await connect();
      transport.stubJson('/users/me', michal);
      final account = await service.addAccount('secret');

      transport.stubStatus('/users/me', 401);

      await expectLater(
        service.revalidate(account),
        throwsA(
          isA<RevokedApiKey>().having(
            (f) => f.message,
            'message',
            allOf(contains('Michal'), contains('no longer works')),
          ),
        ),
      );
    });

    test('a missing key is treated as revoked', () async {
      await connect();
      transport.stubJson('/users/me', michal);
      final account = await service.addAccount('secret');
      keychain.values.clear();

      await expectLater(
        service.revalidate(account),
        throwsA(isA<RevokedApiKey>()),
      );
    });
  });

  group('renaming and removing', () {
    test('a label is used in place of the Immich name', () async {
      await connect();
      transport.stubJson('/users/me', michal);
      final account = await service.addAccount('secret');

      await service.rename(account, 'Me');

      final stored = (await service.accounts()).single;
      expect(AccountsService.labelOf(stored), 'Me');
      expect(stored.name, 'Michal');
    });

    test('clearing the label falls back to the Immich name', () async {
      await connect();
      transport.stubJson('/users/me', michal);
      final account = await service.addAccount('secret');
      await service.rename(account, 'Me');

      await service.rename(account, '   ');

      expect(
        AccountsService.labelOf((await service.accounts()).single),
        'Michal',
      );
    });

    test('removing an Account takes its key with it', () async {
      await connect();
      transport.stubJson('/users/me', michal);
      final account = await service.addAccount('secret');

      await service.remove(account);

      expect(await service.accounts(), isEmpty);
      expect(keychain.values, isEmpty);
    });
  });
}
