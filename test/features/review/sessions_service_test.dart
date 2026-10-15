import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:immich_selector/core/db/app_database.dart';
import 'package:immich_selector/features/review/sessions_service.dart';
import 'package:immich_selector/features/sources/album.dart';
import 'package:immich_selector/features/sources/source.dart';

void main() {
  late AppDatabase db;
  late SessionsService service;

  setUp(() {
    db = AppDatabase(NativeDatabase.memory());
    service = SessionsService(database: db);
  });
  tearDown(() => db.close());

  Source album(String id) => AlbumSource(
    Album(
      id: id,
      name: 'Album $id',
      assetCount: 0,
      viewingAccountId: 'account-1',
      owners: const [],
      createdAt: DateTime(2026, 1, 1),
      updatedAt: DateTime(2026, 1, 1),
    ),
  );

  group('sync', () {
    test('a brand new Session reports no diff', () async {
      final diff = await service.sync(album('1'), {'a', 'b'});

      expect(diff, isNull);
    });

    test('resyncing reports what changed since the last sync', () async {
      await service.sync(album('1'), {'a', 'b'});

      final diff = await service.sync(album('1'), {'b', 'c'});

      expect(diff, isNotNull);
      expect(diff!.added, 1);
      expect(diff.removed, 1);
    });
  });

  group('openSessions', () {
    test('lists a synced Session with its progress', () async {
      final source = album('1');
      await service.sync(source, {'a', 'b'});
      await db.setKept('a', true);

      final sessions = await service.openSessions();

      expect(sessions, hasLength(1));
      final summary = sessions.single;
      expect(summary.source, source);
      expect(summary.counts.kept, 1);
      expect(summary.counts.discarded, 0);
      expect(summary.counts.unreviewed, 1);
    });

    test('excludes an executed Session', () async {
      final source = album('1');
      await service.sync(source, {'a'});
      await db.markExecuted(source.executionKey, DateTime(2026, 1, 2));

      expect(await service.openSessions(), isEmpty);
    });

    test('is empty when nothing has ever been synced', () async {
      expect(await service.openSessions(), isEmpty);
    });

    test(
      'a row that fails to decode is dropped, not fatal to the rest',
      () async {
        await service.sync(album('1'), {'a'});
        await db.syncSession(
          sourceKey: 'bogus',
          sourceJson: 'not valid json at all',
          currentAssetIds: {'z'},
          now: DateTime(2026, 1, 1),
        );
        await service.sync(album('2'), {'b'});

        final sessions = await service.openSessions();

        expect(
          sessions.map((s) => s.source.executionKey),
          containsAll(['album:1', 'album:2']),
        );
        expect(sessions, hasLength(2));
      },
    );
  });

  group('abandon', () {
    test('removes the Session and the marks exclusive to it', () async {
      final source = album('1');
      await service.sync(source, {'a'});
      await db.setKept('a', true);

      await service.abandon(source);

      expect(await service.openSessions(), isEmpty);
      expect(await db.marksFor({'a'}), isEmpty);
    });
  });
}
