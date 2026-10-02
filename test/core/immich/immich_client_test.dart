import 'package:flutter_test/flutter_test.dart';
import 'package:immich_selector/core/immich/immich_client.dart';
import 'package:immich_selector/core/immich/immich_failure.dart';
import 'package:immich_selector/core/immich/immich_user.dart';
import 'package:immich_selector/core/immich/server_version.dart';

import '../../support/fake_transport.dart';

void main() {
  late FakeTransport transport;
  late ImmichClient client;

  setUp(() {
    transport = FakeTransport();
    client = ImmichClient(
      baseUrl: Uri.parse('https://immich.example/api'),
      transport: transport,
    );
  });

  group('serverVersion', () {
    test('reads the version the server reports', () async {
      transport.stubJson('/server/version', {
        'major': 3,
        'minor': 3,
        'patch': 1,
      });

      expect(await client.serverVersion(), const ServerVersion(3, 3, 1));
    });

    test('asks the version endpoint without an API key', () async {
      transport.stubJson('/server/version', {
        'major': 3,
        'minor': 3,
        'patch': 1,
      });

      await client.serverVersion();

      expect(transport.lastRequest.method, 'GET');
      expect(transport.lastRequest.path, '/server/version');
      expect(transport.lastRequest.headers, isNot(contains('x-api-key')));
    });
  });

  group('assertSupportedServer', () {
    test('accepts the minimum supported version', () async {
      transport.stubJson('/server/version', {
        'major': 3,
        'minor': 2,
        'patch': 0,
      });

      expect(
        await client.assertSupportedServer(),
        ImmichClient.minimumServerVersion,
      );
    });

    test('refuses a server older than the search API it depends on', () async {
      transport.stubJson('/server/version', {
        'major': 3,
        'minor': 1,
        'patch': 9,
      });

      await expectLater(
        client.assertSupportedServer(),
        throwsA(
          isA<ServerTooOld>()
              .having((f) => f.found, 'found', const ServerVersion(3, 1, 9))
              .having(
                (f) => f.message,
                'message',
                allOf(contains('3.1.9'), contains('3.2.0')),
              ),
        ),
      );
    });
  });

  group('currentUser', () {
    const payload = {
      'id': 'user-1',
      'name': 'Michal',
      'email': 'michal@example.com',
      'avatarColor': 'primary',
    };

    test('reads the user the key belongs to', () async {
      transport.stubJson('/users/me', payload);

      expect(
        await client.currentUser(apiKey: 'secret'),
        const ImmichUser(
          id: 'user-1',
          name: 'Michal',
          email: 'michal@example.com',
        ),
      );
    });

    test('sends the key in the x-api-key header, never the query', () async {
      transport.stubJson('/users/me', payload);

      await client.currentUser(apiKey: 'secret');

      expect(transport.lastRequest.headers['x-api-key'], 'secret');
      expect(transport.lastRequest.query, isEmpty);
      expect(transport.lastRequest.path, '/users/me');
    });
  });

  group('failures are distinguishable', () {
    test('an unreachable server is not a rejected key', () async {
      transport.stubUnreachable('connection refused');

      await expectLater(
        client.currentUser(apiKey: 'secret'),
        throwsA(isA<ServerUnreachable>()),
      );
    });

    test('a 401 is a rejected key', () async {
      transport.stubStatus('/users/me', 401);

      await expectLater(
        client.currentUser(apiKey: 'secret'),
        throwsA(isA<ApiKeyRejected>()),
      );
    });

    test('a 403 is also a rejected key', () async {
      transport.stubStatus('/users/me', 403);

      await expectLater(
        client.currentUser(apiKey: 'secret'),
        throwsA(isA<ApiKeyRejected>()),
      );
    });

    test('a 500 is neither', () async {
      transport.stubStatus('/users/me', 500);

      await expectLater(
        client.currentUser(apiKey: 'secret'),
        throwsA(isA<UnexpectedResponse>()),
      );
    });

    test('an unparseable body is reported, not thrown raw', () async {
      transport.stubRaw('/users/me', '<html>nope</html>');

      await expectLater(
        client.currentUser(apiKey: 'secret'),
        throwsA(isA<UnexpectedResponse>()),
      );
    });

    test('valid JSON of the wrong shape is reported, not a crash', () async {
      // What a reverse proxy or a non-Immich host behind the URL would say.
      transport.stubJson('/server/version', {'error': 'bad gateway'});

      await expectLater(
        client.serverVersion(),
        throwsA(isA<UnexpectedResponse>()),
      );
    });

    test('a user payload missing a field is reported, not a crash', () async {
      transport.stubJson('/users/me', {'id': 'user-1', 'name': 'Michal'});

      await expectLater(
        client.currentUser(apiKey: 'secret'),
        throwsA(isA<UnexpectedResponse>()),
      );
    });

    test('a GET carries no content-type-bearing body', () async {
      transport.stubJson('/server/version', {
        'major': 3,
        'minor': 3,
        'patch': 0,
      });

      await client.serverVersion();

      expect(transport.lastRequest.jsonBody, isNull);
    });
  });
}
