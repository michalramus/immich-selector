import 'dart:convert';
import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:immich_selector/core/db/app_database.dart';
import 'package:immich_selector/core/immich/immich_asset.dart';
import 'package:immich_selector/core/immich/immich_client.dart';
import 'package:immich_selector/core/immich/transport.dart';
import 'package:immich_selector/features/accounts/accounts_service.dart';
import 'package:immich_selector/features/accounts/api_key_store.dart';
import 'package:immich_selector/features/execute/execute_report.dart';
import 'package:immich_selector/features/execute/execute_service.dart';
import 'package:immich_selector/features/review/marks_service.dart';
import 'package:immich_selector/features/review/review_set.dart';
import 'package:immich_selector/features/sources/album.dart';
import 'package:immich_selector/features/sources/source.dart';

import '../../support/fake_keychain.dart';
import '../../support/fake_transport.dart';

ReviewEntry _entry(
  String assetId, {
  required String ownerId,
  String filename = 'IMG.jpg',
}) => ReviewEntry(
  assetId: assetId,
  ownerId: ownerId,
  viewingAccountId: ownerId,
  filename: filename,
  capturedAt: DateTime(2026, 1, 1),
  mediaType: AssetType.image,
  isStacked: false,
);

Album _album({
  String id = 'album-1',
  String viewingAccountId = 'owner-a',
  List<Owner> owners = const [],
}) => Album(
  id: id,
  name: 'Test Album',
  assetCount: 0,
  createdAt: DateTime(2026, 1, 1),
  updatedAt: DateTime(2026, 1, 1),
  viewingAccountId: viewingAccountId,
  owners: owners,
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late FakeTransport transport;
  late ImmichClient client;
  late AppDatabase db;
  late MarksService marks;
  late FakeKeychain keychain;
  late ApiKeyStore keyStore;
  late AccountsService accounts;
  late Directory reportDir;
  late ExecuteService service;

  setUp(() async {
    transport = FakeTransport();
    client = ImmichClient(
      baseUrl: Uri.parse('https://immich.example/api'),
      transport: transport,
    );
    db = AppDatabase(NativeDatabase.memory());
    marks = MarksService(database: db);
    keychain = FakeKeychain.install();
    keyStore = ApiKeyStore();
    accounts = AccountsService(
      database: db,
      keyStore: keyStore,
      clientFactory: (_) => client,
    );
    reportDir = await Directory.systemTemp.createTemp('execute_service_test');
    service = ExecuteService(
      client: client,
      accounts: accounts,
      marks: marks,
      reportWriter: ExecuteReportWriter(reportDir),
      db: db,
    );
  });

  tearDown(() async {
    marks.dispose();
    await db.close();
    await reportDir.delete(recursive: true);
    keychain.values.clear();
  });

  Future<void> giveKey(String ownerId, String apiKey) =>
      keyStore.write(ownerId, apiKey);

  List<TransportRequest> deleteRequests() =>
      transport.requests.where((r) => r.path == '/assets').toList();

  group('run - real', () {
    test(
      "groups deletes by Owner and sends each with that Owner's key",
      () async {
        await giveKey('owner-a', 'key-a');
        await giveKey('owner-b', 'key-b');
        transport.stubStatus('/assets', 204);

        final reviewSet = ReviewSet([
          _entry('a1', ownerId: 'owner-a'),
          _entry('b1', ownerId: 'owner-b'),
        ]);
        await marks.markSelectionReviewed(['a1', 'b1']);

        await service.run(
          source: AlbumSource(_album()),
          reviewSet: reviewSet,
          accountIdsWithKeys: {'owner-a', 'owner-b'},
          ownersForDisplay: const [],
          dryRun: false,
        );

        final requests = deleteRequests();
        expect(requests, hasLength(2));
        final byKey = {
          for (final r in requests)
            r.headers['x-api-key']:
                (r.jsonBody! as Map<String, Object?>)['ids'],
        };
        expect(byKey['key-a'], ['a1']);
        expect(byKey['key-b'], ['b1']);
      },
    );

    test('batches a single Owner\'s deletes at 100 per call', () async {
      await giveKey('owner-a', 'key-a');
      transport.stubStatus('/assets', 204);

      final ids = List.generate(150, (i) => 'a$i');
      final reviewSet = ReviewSet([
        for (final id in ids) _entry(id, ownerId: 'owner-a'),
      ]);
      await marks.markSelectionReviewed(ids);

      await service.run(
        source: AlbumSource(_album()),
        reviewSet: reviewSet,
        accountIdsWithKeys: {'owner-a'},
        ownersForDisplay: const [],
        dryRun: false,
      );

      final requests = deleteRequests();
      expect(requests, hasLength(2));
      final sizes =
          requests
              .map(
                (r) => ((r.jsonBody! as Map<String, Object?>)['ids']! as List)
                    .length,
              )
              .toList()
            ..sort();
      expect(sizes, [50, 100]);
    });

    test(
      'a failing batch is retried Asset by Asset, attributing each outcome',
      () async {
        await giveKey('owner-a', 'key-a');
        // batch call fails; retries: a1 succeeds, a2 fails, a3 succeeds.
        transport.stubResponses('/assets', [
          const TransportResponse(statusCode: 400, body: ''),
          const TransportResponse(statusCode: 204, body: ''),
          const TransportResponse(statusCode: 400, body: ''),
          const TransportResponse(statusCode: 204, body: ''),
        ]);

        final reviewSet = ReviewSet([
          _entry('a1', ownerId: 'owner-a'),
          _entry('a2', ownerId: 'owner-a'),
          _entry('a3', ownerId: 'owner-a'),
        ]);
        await marks.markSelectionReviewed(['a1', 'a2', 'a3']);

        final result = await service.run(
          source: AlbumSource(_album()),
          reviewSet: reviewSet,
          accountIdsWithKeys: {'owner-a'},
          ownersForDisplay: const [],
          dryRun: false,
        );

        // 1 batch attempt + 3 individual retries.
        expect(deleteRequests(), hasLength(4));
        expect(result.deleted, 2);
        expect(result.failed, 1);

        final byId = {for (final e in result.report.entries) e.assetId: e};
        expect(byId['a1']!.outcome, ExecuteOutcome.deleted);
        expect(byId['a2']!.outcome, ExecuteOutcome.failed);
        expect(byId['a2']!.failureReason, isNotNull);
        expect(byId['a3']!.outcome, ExecuteOutcome.deleted);
      },
    );

    test(
      'a batch rejected with ApiKeyRejected is not retried Asset by Asset',
      () async {
        await giveKey('owner-a', 'revoked-key');
        transport.stubStatus('/assets', 401);

        final reviewSet = ReviewSet([
          _entry('a1', ownerId: 'owner-a'),
          _entry('a2', ownerId: 'owner-a'),
        ]);
        await marks.markSelectionReviewed(['a1', 'a2']);

        final result = await service.run(
          source: AlbumSource(_album()),
          reviewSet: reviewSet,
          accountIdsWithKeys: {'owner-a'},
          ownersForDisplay: const [],
          dryRun: false,
        );

        // One batch attempt, no per-Asset retries - a revoked key fails
        // identically for every Asset, so retrying each one is pure waste.
        expect(deleteRequests(), hasLength(1));
        expect(result.failed, 2);
        expect(
          result.report.entries.every(
            (e) => e.outcome == ExecuteOutcome.failed,
          ),
          isTrue,
        );
      },
    );

    test('a run that deletes nothing (every batch fails) does not mark the '
        'Source executed - nothing on Immich changed, so a retry must stay '
        'possible', () async {
      await giveKey('owner-a', 'key-a');
      transport.stubStatus('/assets', 401);
      final source = AlbumSource(_album());
      final reviewSet = ReviewSet([_entry('a1', ownerId: 'owner-a')]);
      await marks.markSelectionReviewed(['a1']);

      final result = await service.run(
        source: source,
        reviewSet: reviewSet,
        accountIdsWithKeys: {'owner-a'},
        ownersForDisplay: const [],
        dryRun: false,
      );

      expect(result.deleted, 0);
      expect(await db.executedAtFor(source.executionKey), isNull);

      // A second real run is therefore still allowed, not blocked by
      // SourceAlreadyExecuted.
      transport.stubStatus('/assets', 204);
      final retry = await service.run(
        source: source,
        reviewSet: reviewSet,
        accountIdsWithKeys: {'owner-a'},
        ownersForDisplay: const [],
        dryRun: false,
      );
      expect(retry.deleted, 1);
      expect(await db.executedAtFor(source.executionKey), isNotNull);
    });

    test('a successful batch is never retried per-Asset', () async {
      await giveKey('owner-a', 'key-a');
      transport.stubStatus('/assets', 204);

      final reviewSet = ReviewSet([
        _entry('a1', ownerId: 'owner-a'),
        _entry('a2', ownerId: 'owner-a'),
      ]);
      await marks.markSelectionReviewed(['a1', 'a2']);

      await service.run(
        source: AlbumSource(_album()),
        reviewSet: reviewSet,
        accountIdsWithKeys: {'owner-a'},
        ownersForDisplay: const [],
        dryRun: false,
      );

      expect(deleteRequests(), hasLength(1));
    });

    test(
      'a Locked Asset is never sent to delete and is reported locked',
      () async {
        final reviewSet = ReviewSet([
          _entry('a1', ownerId: 'owner-without-key'),
        ]);
        await marks.markSelectionReviewed(['a1']);

        final result = await service.run(
          source: AlbumSource(_album()),
          reviewSet: reviewSet,
          accountIdsWithKeys: const {},
          ownersForDisplay: const [],
          dryRun: false,
        );

        expect(deleteRequests(), isEmpty);
        expect(result.locked, 1);
        expect(result.report.entries.single.outcome, ExecuteOutcome.locked);
        expect(result.report.entries.single.ownerName, 'owner-without-key');
      },
    );

    test('marks the Source executed, and a second real run throws', () async {
      await giveKey('owner-a', 'key-a');
      transport.stubStatus('/assets', 204);
      final source = AlbumSource(_album());
      final reviewSet = ReviewSet([_entry('a1', ownerId: 'owner-a')]);
      await marks.markSelectionReviewed(['a1']);

      await service.run(
        source: source,
        reviewSet: reviewSet,
        accountIdsWithKeys: {'owner-a'},
        ownersForDisplay: const [],
        dryRun: false,
      );
      final requestsAfterFirstRun = transport.requests.length;

      await expectLater(
        service.run(
          source: source,
          reviewSet: reviewSet,
          accountIdsWithKeys: {'owner-a'},
          ownersForDisplay: const [],
          dryRun: false,
        ),
        throwsA(isA<SourceAlreadyExecuted>()),
      );
      expect(transport.requests, hasLength(requestsAfterFirstRun));
    });

    test(
      'Unreviewed Assets block the run unless opted into as Discard',
      () async {
        await giveKey('owner-a', 'key-a');
        final reviewSet = ReviewSet([_entry('a1', ownerId: 'owner-a')]);
        // a1 left Unreviewed.

        await expectLater(
          service.run(
            source: AlbumSource(_album()),
            reviewSet: reviewSet,
            accountIdsWithKeys: {'owner-a'},
            ownersForDisplay: const [],
            dryRun: false,
          ),
          throwsA(isA<ExecuteBlockedByUnreviewed>()),
        );
        expect(deleteRequests(), isEmpty);

        transport.stubStatus('/assets', 204);
        final result = await service.run(
          source: AlbumSource(_album()),
          reviewSet: reviewSet,
          accountIdsWithKeys: {'owner-a'},
          ownersForDisplay: const [],
          dryRun: false,
          treatUnreviewedAsDiscard: true,
        );

        expect(result.deleted, 1);
        expect(marks.stateOf('a1').reviewed, isTrue);
        expect(marks.stateOf('a1').kept, isFalse);
        expect(deleteRequests(), hasLength(1));
      },
    );

    test('writes the report before deleting (pending) and after (final), same file', () async {
      await giveKey('owner-a', 'key-a');
      transport.stubStatus('/assets', 204);
      final reviewSet = ReviewSet([_entry('a1', ownerId: 'owner-a')]);
      await marks.markSelectionReviewed(['a1']);

      String? midRunOutcome;
      await service.run(
        source: AlbumSource(_album()),
        reviewSet: reviewSet,
        accountIdsWithKeys: {'owner-a'},
        ownersForDisplay: const [],
        dryRun: false,
        onProgress: (done, total) {
          // The "after" rewrite happens once the whole run completes, after
          // every onProgress call - so mid-run the file on disk must still
          // carry the "before" (pending) outcome.
          final file = reportDir.listSync().whereType<File>().single;
          final report = file.readAsStringSync();
          midRunOutcome = RegExp('"outcome":"(\\w+)"')
              .firstMatch(report)
              ?.group(1);
        },
      );

      expect(midRunOutcome, 'pending');
      final finalFile = reportDir.listSync().whereType<File>().single;
      expect(finalFile.readAsStringSync(), contains('"outcome":"deleted"'));
    });

    test('the report names ids, owners, filenames and timestamps', () async {
      await giveKey('owner-a', 'key-a');
      transport.stubStatus('/assets', 204);
      final reviewSet = ReviewSet([
        _entry('a1', ownerId: 'owner-a', filename: 'sunset.jpg'),
      ]);
      await marks.markSelectionReviewed(['a1']);

      final result = await service.run(
        source: AlbumSource(_album()),
        reviewSet: reviewSet,
        accountIdsWithKeys: {'owner-a'},
        ownersForDisplay: const [
          Owner(
            id: 'owner-a',
            displayName: 'Alice',
            assetCount: 1,
            hasAccount: true,
          ),
        ],
        dryRun: false,
      );

      final entry = result.report.entries.single;
      expect(entry.assetId, 'a1');
      expect(entry.ownerId, 'owner-a');
      expect(entry.ownerName, 'Alice');
      expect(entry.filename, 'sunset.jpg');
      expect(entry.capturedAt, DateTime(2026, 1, 1));
      expect(entry.outcome, ExecuteOutcome.deleted);
    });
  });

  group('run - dry', () {
    test('issues zero DELETE requests and reports what would happen', () async {
      final reviewSet = ReviewSet([
        _entry('a1', ownerId: 'owner-a'),
        _entry('a2', ownerId: 'owner-without-key'),
      ]);
      await marks.markSelectionReviewed(['a1', 'a2']);

      final result = await service.run(
        source: AlbumSource(_album()),
        reviewSet: reviewSet,
        accountIdsWithKeys: {'owner-a'},
        ownersForDisplay: const [],
        dryRun: true,
      );

      expect(transport.requests, isEmpty);
      expect(result.locked, 1);
      final byId = {for (final e in result.report.entries) e.assetId: e};
      expect(byId['a1']!.outcome, ExecuteOutcome.wouldDelete);
      expect(byId['a2']!.outcome, ExecuteOutcome.locked);
    });

    test('a dry run never checks or sets the executed guard', () async {
      final reviewSet = ReviewSet([_entry('a1', ownerId: 'owner-a')]);
      await marks.markSelectionReviewed(['a1']);
      final source = AlbumSource(_album());

      await service.run(
        source: source,
        reviewSet: reviewSet,
        accountIdsWithKeys: {'owner-a'},
        ownersForDisplay: const [],
        dryRun: true,
      );

      expect(await db.executedAtFor(source.executionKey), isNull);

      // A dry run after a dry run is still fine - only a real run guards.
      await service.run(
        source: source,
        reviewSet: reviewSet,
        accountIdsWithKeys: {'owner-a'},
        ownersForDisplay: const [],
        dryRun: true,
      );
    });
  });

  group('removeFromAlbum', () {
    test(
      "uses the Album's viewingAccountId key, not each Asset's own Owner",
      () async {
        await giveKey('owner-a', 'album-viewer-key');
        final album = _album(viewingAccountId: 'owner-a');
        transport.stubJson('/albums/album-1/assets', [
          {'id': 'a1', 'success': true},
          {
            'id': 'a2',
            'success': false,
            'error': 'no_permission',
            'errorMessage': 'nope',
          },
        ]);

        final result = await service.removeFromAlbum(
          album: album,
          sourceKey: 'album:album-1',
          discardEntries: [
            _entry('a1', ownerId: 'owner-x'),
            _entry('a2', ownerId: 'owner-y'),
          ],
          ownerNames: const {'owner-x': 'X', 'owner-y': 'Y'},
        );

        expect(transport.lastRequest.headers['x-api-key'], 'album-viewer-key');
        expect(result.removed, 1);
        expect(result.failed, 1);
        final byId = {for (final e in result.report.entries) e.assetId: e};
        expect(byId['a1']!.outcome, ExecuteOutcome.removedFromAlbum);
        expect(byId['a1']!.ownerName, 'X');
        expect(byId['a2']!.outcome, ExecuteOutcome.failed);
        expect(byId['a2']!.failureReason, 'nope');
      },
    );

    test('batches at 100 per call', () async {
      await giveKey('owner-a', 'key-a');
      final album = _album(viewingAccountId: 'owner-a');
      final ids = List.generate(150, (i) => 'a$i');

      transport.stubJsonSequence('/albums/album-1/assets', [
        [
          for (final id in ids.take(100)) {'id': id, 'success': true},
        ],
        [
          for (final id in ids.skip(100)) {'id': id, 'success': true},
        ],
      ]);

      final result = await service.removeFromAlbum(
        album: album,
        sourceKey: 'album:album-1',
        discardEntries: [for (final id in ids) _entry(id, ownerId: 'owner-a')],
      );

      final requests = transport.requests
          .where((r) => r.path == '/albums/album-1/assets')
          .toList();
      expect(requests, hasLength(2));
      expect(result.removed, 150);
    });

    test('an id in the response outside the requested batch is skipped, not a crash', () async {
      await giveKey('owner-a', 'album-viewer-key');
      final album = _album(viewingAccountId: 'owner-a');
      transport.stubJson('/albums/album-1/assets', [
        {'id': 'a1', 'success': true},
        {'id': 'unexpected-id', 'success': true},
      ]);

      final result = await service.removeFromAlbum(
        album: album,
        sourceKey: 'album:album-1',
        discardEntries: [_entry('a1', ownerId: 'owner-a')],
      );

      expect(result.removed, 1);
      expect(result.report.entries, hasLength(1));
    });

    test('a batch that throws is attributed to every Asset in it, '
        "without losing the other batches' results", () async {
      await giveKey('owner-a', 'album-viewer-key');
      final album = _album(viewingAccountId: 'owner-a');
      final ids = List.generate(150, (i) => 'a$i');

      transport.stubResponses('/albums/album-1/assets', [
        const TransportResponse(statusCode: 500, body: ''),
        TransportResponse(
          statusCode: 200,
          body: jsonEncode([
            for (final id in ids.skip(100)) {'id': id, 'success': true},
          ]),
        ),
      ]);

      final result = await service.removeFromAlbum(
        album: album,
        sourceKey: 'album:album-1',
        discardEntries: [for (final id in ids) _entry(id, ownerId: 'owner-a')],
      );

      expect(result.removed, 50);
      expect(result.failed, 100);
      expect(result.report.entries, hasLength(150));
    });

    test('does not touch the executed guard', () async {
      await giveKey('owner-a', 'key-a');
      final album = _album(id: 'album-2', viewingAccountId: 'owner-a');
      transport.stubJson('/albums/album-2/assets', [
        {'id': 'a1', 'success': true},
      ]);

      await service.removeFromAlbum(
        album: album,
        sourceKey: 'album:album-2',
        discardEntries: [_entry('a1', ownerId: 'owner-a')],
      );

      final source = AlbumSource(
        _album(id: 'album-2', viewingAccountId: 'owner-a'),
      );
      expect(await db.executedAtFor(source.executionKey), isNull);
    });
  });
}
