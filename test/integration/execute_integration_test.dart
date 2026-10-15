// Proves Execute end to end against a real Immich server - the one
// irreversible path in this app - rather than only against `FakeTransport`.
//
// Opt-in and structurally incapable of touching a real library:
//
// - This whole group is skipped unless `RUN_IMMICH_INTEGRATION_TESTS=1` is
//   set. A plain `flutter test` run, including CI, never reaches the
//   network here.
// - [_testServerUrl] is a hardcoded `localhost` constant tied to
//   `docker-compose.test.yml`'s fixed port - never read from this app's own
//   `AccountsService`/database/settings, and never from an environment
//   variable either, which could be pointed anywhere. There is no code path
//   here that can touch a real library.
//
// This test assumes the throwaway stack is already up:
//
//   docker compose -f docker-compose.test.yml up -d
//   RUN_IMMICH_INTEGRATION_TESTS=1 fvm flutter test test/integration
//   docker compose -f docker-compose.test.yml down -v
//
// The test itself never manages that lifecycle - bringing the stack up and
// tearing it down is the human/CI step around it, same as any other
// docker-compose-backed integration suite.
//
// This file was written and statically checked (`flutter analyze`) without
// Docker available in that environment - its daemon wasn't running, so
// nothing below has been run live yet. Endpoint shapes for the admin
// bootstrap (sign-up/login/api-key/user/album creation) are sourced from
// Immich's own DTOs, not guessed, but the one genuinely uncertain piece is
// the forced-batch-failure assertion in the last test - whether Immich 400s
// an entire `DELETE /assets` batch over one bogus id (the assumption this
// test is built on) or silently ignores it. Whoever first runs this live
// should double check that one.

import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:immich_selector/core/db/app_database.dart';
import 'package:immich_selector/core/immich/http_client_transport.dart';
import 'package:immich_selector/core/immich/immich_asset.dart';
import 'package:immich_selector/core/immich/immich_client.dart';
import 'package:immich_selector/features/accounts/accounts_service.dart';
import 'package:immich_selector/features/accounts/api_key_store.dart';
import 'package:immich_selector/features/execute/execute_report.dart';
import 'package:immich_selector/features/execute/execute_service.dart';
import 'package:immich_selector/features/review/marks_service.dart';
import 'package:immich_selector/features/review/review_set.dart';
import 'package:immich_selector/features/sources/album.dart';
import 'package:immich_selector/features/sources/source.dart';

import '../support/fake_keychain.dart';

/// A syntactically-valid v4-shaped UUID with no corresponding Asset - this
/// project has no `uuid` dependency, and a bogus id for the forced-failure
/// test doesn't need a real one, just the shape `uuidv4()` validation on
/// Immich's side expects.
String _fakeUuid() {
  final random = Random();
  String hex(int digits) =>
      List.generate(digits, (_) => random.nextInt(16).toRadixString(16)).join();
  return '${hex(8)}-${hex(4)}-4${hex(3)}-a${hex(3)}-${hex(12)}';
}

final _runIntegration =
    Platform.environment['RUN_IMMICH_INTEGRATION_TESTS'] == '1';

// Matches docker-compose.test.yml's fixed, non-default port. Never derived
// from anything configurable - see the file header.
const _testServerUrl = 'http://localhost:2285/api';

const _adminEmail = 'admin@execute-integration-test.local';
const _adminPassword = 'throwaway-test-password-1';
const _user2Email = 'owner2@execute-integration-test.local';
const _user2Password = 'throwaway-test-password-2';
const _user3Email = 'locked-owner@execute-integration-test.local';
const _user3Password = 'throwaway-test-password-3';

void main() {
  group('Execute against a real Immich instance', skip: !_runIntegration, () {
    late _SeededServer seeded;

    setUpAll(() async {
      seeded = await _seedServer();
    });

    test('dry run issues no deletions and reports every Asset', () async {
      final fixture = await _Fixture.create();
      addTearDown(fixture.dispose);

      final entries = [seeded.adminAssets[0], seeded.user2Assets[0]];
      await fixture.markDiscard(entries);

      final result = await fixture.service.run(
        source: _sourceFor(seeded, entries),
        reviewSet: ReviewSet(entries),
        accountIdsWithKeys: {seeded.adminId, seeded.user2Id},
        ownersForDisplay: seeded.owners,
        dryRun: true,
      );

      expect(result.dryRun, isTrue);
      expect(result.report.entries, hasLength(2));
      expect(
        result.report.entries.every(
          (e) => e.outcome == ExecuteOutcome.wouldDelete,
        ),
        isTrue,
      );
      // Zero DELETE requests went out - checked the only way available
      // against a real server: the Assets are still there afterward.
      for (final entry in entries) {
        expect(await _assetExists(seeded, entry.assetId), isTrue);
      }
    });

    test(
      'a real run deletes each Owner\'s Assets through that Owner\'s own key',
      () async {
        final fixture = await _Fixture.create();
        addTearDown(fixture.dispose);

        final entries = [seeded.adminAssets[1], seeded.user2Assets[1]];
        await fixture.markDiscard(entries);

        final result = await fixture.service.run(
          source: _sourceFor(seeded, entries),
          reviewSet: ReviewSet(entries),
          accountIdsWithKeys: {seeded.adminId, seeded.user2Id},
          ownersForDisplay: seeded.owners,
          dryRun: false,
        );

        expect(result.deleted, 2);
        expect(result.failed, 0);
        for (final entry in entries) {
          expect(await _assetExists(seeded, entry.assetId), isFalse);
        }
      },
    );

    test(
      'a Locked Owner\'s Asset is never touched and is named in the report',
      () async {
        final fixture = await _Fixture.create();
        addTearDown(fixture.dispose);

        final locked = seeded.user3Assets[0];
        final deletable = seeded.adminAssets[2];
        final entries = [locked, deletable];
        await fixture.markDiscard(entries);

        final result = await fixture.service.run(
          source: _sourceFor(seeded, entries),
          reviewSet: ReviewSet(entries),
          // user3 is deliberately never registered as an Account - see
          // _seedServer - so this app holds no key for them at all.
          accountIdsWithKeys: {seeded.adminId, seeded.user2Id},
          ownersForDisplay: seeded.owners,
          dryRun: false,
        );

        expect(result.locked, 1);
        expect(await _assetExists(seeded, locked.assetId), isTrue);
        expect(await _assetExists(seeded, deletable.assetId), isFalse);

        final lockedReportEntry = result.report.entries.firstWhere(
          (e) => e.assetId == locked.assetId,
        );
        expect(lockedReportEntry.outcome, ExecuteOutcome.locked);
        expect(lockedReportEntry.ownerName, seeded.user3Name);
      },
    );

    test('Remove from Album detaches an Asset but leaves it in its Owner\'s library', () async {
      final fixture = await _Fixture.create();
      addTearDown(fixture.dispose);

      final entries = [seeded.removeAlbumAssets[0]];
      await fixture.markDiscard(entries);

      final result = await fixture.service.removeFromAlbum(
        album: Album(
          id: seeded.removeAlbum.id,
          name: seeded.removeAlbum.name,
          assetCount: entries.length,
          viewingAccountId: seeded.adminId,
          owners: seeded.owners,
          createdAt: DateTime.now(),
          updatedAt: DateTime.now(),
        ),
        sourceKey: 'album:${seeded.removeAlbum.id}',
        discardEntries: entries,
        ownerNames: {seeded.adminId: 'Admin'},
      );

      expect(result.removed, 1);
      expect(result.failed, 0);
      // Still exists - Remove from Album must never delete the file.
      expect(await _assetExists(seeded, entries[0].assetId), isTrue);
      final stillInAlbum = await seeded.adminClient.searchAlbumAssets(
        apiKey: seeded.adminApiKey,
        albumId: seeded.removeAlbum.id,
      );
      expect(
        stillInAlbum.assets.any((a) => a.id == entries[0].assetId),
        isFalse,
      );
    });

    test(
      'a batch rejected over one bogus id is retried Asset by Asset',
      () async {
        final fixture = await _Fixture.create();
        addTearDown(fixture.dispose);

        final real = seeded.adminAssets[3];
        final bogus = ReviewEntry(
          assetId: _fakeUuid(),
          ownerId: seeded.adminId,
          viewingAccountId: seeded.adminId,
          filename: 'does-not-exist.jpg',
          capturedAt: DateTime.now(),
          mediaType: AssetType.image,
          isStacked: false,
        );
        final entries = [real, bogus];
        await fixture.markDiscard(entries);

        final result = await fixture.service.run(
          source: _sourceFor(seeded, entries),
          reviewSet: ReviewSet(entries),
          accountIdsWithKeys: {seeded.adminId, seeded.user2Id},
          ownersForDisplay: seeded.owners,
          dryRun: false,
        );

        // See the file header: if Immich tolerates an unknown id inside a
        // batch instead of rejecting the whole batch, this assertion is the
        // one to revisit first.
        expect(result.deleted, 1);
        expect(result.failed, 1);
        expect(await _assetExists(seeded, real.assetId), isFalse);

        final bogusEntry = result.report.entries.firstWhere(
          (e) => e.assetId == bogus.assetId,
        );
        expect(bogusEntry.outcome, ExecuteOutcome.failed);
        expect(bogusEntry.failureReason, isNotNull);
      },
    );
  });
}

AlbumSource _sourceFor(_SeededServer seeded, List<ReviewEntry> entries) =>
    AlbumSource(
      Album(
        id: seeded.mainAlbum.id,
        name: seeded.mainAlbum.name,
        assetCount: entries.length,
        viewingAccountId: seeded.adminId,
        owners: seeded.owners,
        createdAt: DateTime.now(),
        updatedAt: DateTime.now(),
      ),
    );

Future<bool> _assetExists(_SeededServer seeded, String assetId) async {
  final response = await http.get(
    Uri.parse('$_testServerUrl/assets/$assetId'),
    headers: {'x-api-key': seeded.adminApiKey},
  );
  // A trashed-but-not-yet-expunged Asset still 200s with isTrashed: true;
  // only a 404 means genuinely gone. Trash is exactly where a real delete
  // must land it (never permanent), so isTrashed: true counts as deleted
  // for these assertions.
  if (response.statusCode == 404) return false;
  if (response.statusCode != 200) return true;
  final body = jsonDecode(response.body) as Map<String, Object?>;
  return body['isTrashed'] != true;
}

/// Everything set up once per test run: three real Immich users (two
/// configured with a key, one deliberately not - the Locked case), their
/// uploaded junk Assets, and two Albums.
class _SeededServer {
  _SeededServer({
    required this.adminId,
    required this.adminApiKey,
    required this.adminClient,
    required this.user2Id,
    required this.user3Name,
    required this.adminAssets,
    required this.user2Assets,
    required this.user3Assets,
    required this.removeAlbumAssets,
    required this.mainAlbum,
    required this.removeAlbum,
    required this.owners,
  });

  final String adminId;
  final String adminApiKey;
  final ImmichClient adminClient;
  final String user2Id;
  final String user3Name;

  final List<ReviewEntry> adminAssets;
  final List<ReviewEntry> user2Assets;
  final List<ReviewEntry> user3Assets;
  final List<ReviewEntry> removeAlbumAssets;

  final _SeededAlbum mainAlbum;
  final _SeededAlbum removeAlbum;
  final List<Owner> owners;
}

class _SeededAlbum {
  const _SeededAlbum(this.id, this.name);
  final String id;
  final String name;
}

Future<_SeededServer> _seedServer() async {
  final uri = Uri.parse(_testServerUrl);

  // Admin sign-up only succeeds once per fresh database; a rerun against an
  // already-seeded stack is expected to 400 here and is ignored.
  await http.post(
    Uri.parse('$_testServerUrl/auth/admin-sign-up'),
    headers: {'content-type': 'application/json'},
    body: jsonEncode({
      'email': _adminEmail,
      'password': _adminPassword,
      'name': 'Admin',
    }),
  );

  final adminToken = await _login(_adminEmail, _adminPassword);
  final adminId = await _userId(adminToken);
  final adminApiKey = await _createApiKey(adminToken, 'admin-test-key');

  final user2Id = await _createUser(
    adminToken,
    _user2Email,
    _user2Password,
    'Owner Two',
  );
  final user2Token = await _login(_user2Email, _user2Password);
  final user2ApiKey = await _createApiKey(user2Token, 'owner2-test-key');

  final user3Id = await _createUser(
    adminToken,
    _user3Email,
    _user3Password,
    'Locked Owner',
  );
  final user3Token = await _login(_user3Email, _user3Password);
  // user3's key is used only to upload/share during setup - it is
  // deliberately never registered with this app's AccountsService, which is
  // what makes their Assets genuinely Locked below.
  final user3ApiKey = await _createApiKey(user3Token, 'locked-owner-test-key');

  final adminClient = ImmichClient(
    baseUrl: uri,
    transport: HttpClientTransport(baseUrl: uri),
  );

  Future<ReviewEntry> upload(String apiKey, String ownerId, String name) async {
    final assetId = await _uploadJunkAsset(apiKey, name);
    return ReviewEntry(
      assetId: assetId,
      ownerId: ownerId,
      viewingAccountId: ownerId,
      filename: name,
      capturedAt: DateTime.now(),
      mediaType: AssetType.image,
      isStacked: false,
    );
  }

  final adminAssets = [
    for (var i = 0; i < 4; i++)
      await upload(adminApiKey, adminId, 'admin-$i.jpg'),
  ];
  final user2Assets = [
    for (var i = 0; i < 2; i++)
      await upload(user2ApiKey, user2Id, 'owner2-$i.jpg'),
  ];
  final user3Assets = [await upload(user3ApiKey, user3Id, 'locked-0.jpg')];
  final removeAlbumAssets = [
    await upload(adminApiKey, adminId, 'remove-0.jpg'),
  ];

  final mainAlbumId = await _createAlbum(
    adminApiKey,
    'Execute integration test',
    [...adminAssets, ...removeAlbumAssets].map((e) => e.assetId).toList(),
    editorIds: [user2Id, user3Id],
  );
  // user2 and user3 add their own Assets themselves - admin has no read
  // access to someone else's library without it being shared first, which
  // adding assetIds up front at creation time would have required too.
  await _addToAlbum(
    user2ApiKey,
    mainAlbumId,
    user2Assets.map((e) => e.assetId).toList(),
  );
  await _addToAlbum(
    user3ApiKey,
    mainAlbumId,
    user3Assets.map((e) => e.assetId).toList(),
  );

  final removeAlbumId = await _createAlbum(
    adminApiKey,
    'Remove from Album integration test',
    removeAlbumAssets.map((e) => e.assetId).toList(),
    editorIds: const [],
  );

  return _SeededServer(
    adminId: adminId,
    adminApiKey: adminApiKey,
    adminClient: adminClient,
    user2Id: user2Id,
    user3Name: 'Locked Owner',
    adminAssets: adminAssets,
    user2Assets: user2Assets,
    user3Assets: user3Assets,
    removeAlbumAssets: removeAlbumAssets,
    mainAlbum: _SeededAlbum(mainAlbumId, 'Execute integration test'),
    removeAlbum: _SeededAlbum(
      removeAlbumId,
      'Remove from Album integration test',
    ),
    owners: [
      Owner(
        id: adminId,
        displayName: 'Admin',
        assetCount: adminAssets.length,
        hasAccount: true,
      ),
      Owner(
        id: user2Id,
        displayName: 'Owner Two',
        assetCount: user2Assets.length,
        hasAccount: true,
      ),
      Owner(
        id: user3Id,
        displayName: 'Locked Owner',
        assetCount: user3Assets.length,
        hasAccount: false,
      ),
    ],
  );
}

Future<String> _login(String email, String password) async {
  final response = await http.post(
    Uri.parse('$_testServerUrl/auth/login'),
    headers: {'content-type': 'application/json'},
    body: jsonEncode({'email': email, 'password': password}),
  );
  final body = jsonDecode(response.body) as Map<String, Object?>;
  return body['accessToken']! as String;
}

Future<String> _userId(String accessToken) async {
  final response = await http.get(
    Uri.parse('$_testServerUrl/users/me'),
    headers: {'authorization': 'Bearer $accessToken'},
  );
  final body = jsonDecode(response.body) as Map<String, Object?>;
  return body['id']! as String;
}

Future<String> _createApiKey(String accessToken, String name) async {
  final response = await http.post(
    Uri.parse('$_testServerUrl/api-keys'),
    headers: {
      'authorization': 'Bearer $accessToken',
      'content-type': 'application/json',
    },
    body: jsonEncode({
      'name': name,
      'permissions': ['all'],
    }),
  );
  final body = jsonDecode(response.body) as Map<String, Object?>;
  return body['secret']! as String;
}

Future<String> _createUser(
  String adminAccessToken,
  String email,
  String password,
  String name,
) async {
  final response = await http.post(
    Uri.parse('$_testServerUrl/admin/users'),
    headers: {
      'authorization': 'Bearer $adminAccessToken',
      'content-type': 'application/json',
    },
    body: jsonEncode({'email': email, 'password': password, 'name': name}),
  );
  final body = jsonDecode(response.body) as Map<String, Object?>;
  return body['id']! as String;
}

Future<String> _uploadJunkAsset(String apiKey, String filename) async {
  final request = http.MultipartRequest(
    'POST',
    Uri.parse('$_testServerUrl/assets'),
  )..headers['x-api-key'] = apiKey;
  final now = DateTime.now().toIso8601String();
  request.fields['fileCreatedAt'] = now;
  request.fields['fileModifiedAt'] = now;
  // A tiny, syntactically-junk JPEG is enough - nothing here ever decodes
  // or renders it.
  request.files.add(
    http.MultipartFile.fromBytes('assetData', const [
      0xFF,
      0xD8,
      0xFF,
      0xD9,
    ], filename: filename),
  );
  final streamed = await request.send();
  final body = await streamed.stream.bytesToString();
  final decoded = jsonDecode(body) as Map<String, Object?>;
  return decoded['id']! as String;
}

Future<String> _createAlbum(
  String apiKey,
  String albumName,
  List<String> assetIds, {
  required List<String> editorIds,
}) async {
  final response = await http.post(
    Uri.parse('$_testServerUrl/albums'),
    headers: {'x-api-key': apiKey, 'content-type': 'application/json'},
    body: jsonEncode({
      'albumName': albumName,
      'assetIds': assetIds,
      if (editorIds.isNotEmpty)
        'albumUsers': [
          for (final userId in editorIds) {'userId': userId, 'role': 'editor'},
        ],
    }),
  );
  final body = jsonDecode(response.body) as Map<String, Object?>;
  return body['id']! as String;
}

Future<void> _addToAlbum(
  String apiKey,
  String albumId,
  List<String> assetIds,
) async {
  if (assetIds.isEmpty) return;
  await http.put(
    Uri.parse('$_testServerUrl/albums/$albumId/assets'),
    headers: {'x-api-key': apiKey, 'content-type': 'application/json'},
    body: jsonEncode({'ids': assetIds}),
  );
}

/// Per-test production wiring: a fresh in-memory [AppDatabase] (so one
/// test's marks/executed-guard state never leaks into another's) and a real
/// [ExecuteService] talking to the already-seeded server through
/// [AccountsService]-stored keys, same as the app itself would.
class _Fixture {
  _Fixture._(this._db, this.service, this._marks);

  final AppDatabase _db;
  final ExecuteService service;
  final MarksService _marks;

  static Future<_Fixture> create() async {
    FakeKeychain.install();
    final db = AppDatabase(NativeDatabase.memory());
    final uri = Uri.parse(_testServerUrl);
    final client = ImmichClient(
      baseUrl: uri,
      transport: HttpClientTransport(baseUrl: uri),
    );
    final accounts = AccountsService(
      database: db,
      keyStore: ApiKeyStore(),
      clientFactory: (baseUrl) => ImmichClient(
        baseUrl: baseUrl,
        transport: HttpClientTransport(baseUrl: baseUrl),
      ),
    );
    await accounts.setServerUrl(_testServerUrl);

    final adminToken = await _login(_adminEmail, _adminPassword);
    final adminApiKey = await _createApiKey(
      adminToken,
      'fixture-admin-${DateTime.now().microsecondsSinceEpoch}',
    );
    final user2Token = await _login(_user2Email, _user2Password);
    final user2ApiKey = await _createApiKey(
      user2Token,
      'fixture-owner2-${DateTime.now().microsecondsSinceEpoch}',
    );
    await accounts.addAccount(adminApiKey);
    await accounts.addAccount(user2ApiKey);
    // user3's key is never added here - see _seedServer's comment.

    final tempDir = await Directory.systemTemp.createTemp(
      'execute_integration_test',
    );
    final marks = MarksService(database: db);

    final service = ExecuteService(
      client: client,
      accounts: accounts,
      marks: marks,
      reportWriter: ExecuteReportWriter(tempDir),
      db: db,
    );
    return _Fixture._(db, service, marks);
  }

  Future<void> markDiscard(List<ReviewEntry> entries) =>
      _marks.markSelectionReviewed([for (final e in entries) e.assetId]);

  Future<void> dispose() async {
    _marks.dispose();
    await _db.close();
  }
}
