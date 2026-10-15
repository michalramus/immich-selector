import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:immich_selector/core/db/app_database.dart';

void main() {
  late AppDatabase db;

  setUp(() => db = AppDatabase(NativeDatabase.memory()));
  tearDown(() => db.close());

  test('has no server URL until one is set', () async {
    expect(await db.serverUrl(), isNull);
  });

  test('stores and replaces the server URL', () async {
    await db.setServerUrl('https://immich.example/api');
    expect(await db.serverUrl(), 'https://immich.example/api');

    await db.setServerUrl('https://moved.example/api');
    expect(await db.serverUrl(), 'https://moved.example/api');
  });

  test('stores several Accounts in the order they were added', () async {
    await db.upsertAccount(_account('a', addedAt: DateTime(2026, 1, 1)));
    await db.upsertAccount(_account('b', addedAt: DateTime(2026, 1, 2)));

    expect((await db.allAccounts()).map((a) => a.id), ['a', 'b']);
  });

  test('renames an Account without touching the name Immich reports', () async {
    await db.upsertAccount(_account('a'));

    await db.renameAccount('a', 'Wife');

    final stored = (await db.allAccounts()).single;
    expect(stored.label, 'Wife');
    expect(stored.name, 'Name of a');
  });

  test('removes an Account', () async {
    await db.upsertAccount(_account('a'));
    await db.upsertAccount(_account('b'));

    await db.deleteAccount('a');

    expect((await db.allAccounts()).map((a) => a.id), ['b']);
  });

  test('re-adding a known Account updates rather than duplicates', () async {
    await db.upsertAccount(_account('a'));
    await db.upsertAccount(_account('a').copyWith(name: 'Renamed upstream'));

    final all = await db.allAccounts();
    expect(all, hasLength(1));
    expect(all.single.name, 'Renamed upstream');
  });

  test('has no cache budget until one is set', () async {
    expect(await db.cacheBudgetBytes(), isNull);
  });

  test('stores and replaces the cache budget', () async {
    await db.setCacheBudgetBytes(1024);
    expect(await db.cacheBudgetBytes(), 1024);

    await db.setCacheBudgetBytes(2048);
    expect(await db.cacheBudgetBytes(), 2048);
  });

  test('setting the cache budget does not clear the server URL', () async {
    await db.setServerUrl('https://immich.example/api');
    await db.setCacheBudgetBytes(1024);

    expect(await db.serverUrl(), 'https://immich.example/api');
    expect(await db.cacheBudgetBytes(), 1024);
  });

  test('setting the server URL does not clear the cache budget', () async {
    await db.setCacheBudgetBytes(1024);
    await db.setServerUrl('https://immich.example/api');

    expect(await db.cacheBudgetBytes(), 1024);
  });

  test('has no default-mute preference until one is set', () async {
    expect(await db.defaultMuted(), isNull);
  });

  test('stores and replaces the default-mute preference', () async {
    await db.setDefaultMuted(true);
    expect(await db.defaultMuted(), isTrue);

    await db.setDefaultMuted(false);
    expect(await db.defaultMuted(), isFalse);
  });

  test(
    'setting the default-mute preference does not clear the cache budget',
    () async {
      await db.setCacheBudgetBytes(1024);
      await db.setDefaultMuted(false);

      expect(await db.cacheBudgetBytes(), 1024);
    },
  );

  test('opens at the current schema version', () {
    expect(db.schemaVersion, 6);
  });

  group('executed sources', () {
    test('has no executedAt until one is set', () async {
      expect(await db.executedAtFor('album:1'), isNull);
    });

    test('markExecuted then executedAtFor round-trips the timestamp', () async {
      final at = DateTime(2026, 1, 2, 3, 4, 5);

      await db.markExecuted('album:1', at);

      expect(await db.executedAtFor('album:1'), at);
    });

    test(
      'marking the same sourceKey again updates rather than duplicates',
      () async {
        await db.markExecuted('album:1', DateTime(2026, 1, 1));
        await db.markExecuted('album:1', DateTime(2026, 1, 2));

        expect(await db.executedAtFor('album:1'), DateTime(2026, 1, 2));
      },
    );

    test('different sourceKeys are tracked independently', () async {
      await db.markExecuted('album:1', DateTime(2026, 1, 1));

      expect(await db.executedAtFor('album:2'), isNull);
    });
  });

  group('marks', () {
    test('has no mark until one is set', () async {
      expect(await db.watchMarks().first, isEmpty);
    });

    test('setKept(true) implies reviewed', () async {
      await db.setKept('asset-1', true);

      final row = (await db.watchMarks().first).single;
      expect(row.kept, isTrue);
      expect(row.reviewed, isTrue);
    });

    test('setKept(false) after being kept leaves reviewed true', () async {
      await db.setKept('asset-1', true);
      await db.setKept('asset-1', false);

      final row = (await db.watchMarks().first).single;
      expect(row.kept, isFalse);
      expect(row.reviewed, isTrue);
    });

    test('markReviewed does not touch kept', () async {
      await db.setKept('asset-1', true);
      await db.markReviewed('asset-1');

      final row = (await db.watchMarks().first).single;
      expect(row.kept, isTrue);
      expect(row.reviewed, isTrue);
    });

    test('markReviewed on a fresh Asset sets reviewed without Keep', () async {
      await db.markReviewed('asset-1');

      final row = (await db.watchMarks().first).single;
      expect(row.kept, isFalse);
      expect(row.reviewed, isTrue);
    });

    test(
      'restoreMark sets both fields exactly, including back to Unreviewed',
      () async {
        await db.setKept('asset-1', true);

        await db.restoreMark('asset-1', kept: false, reviewed: false);

        final row = (await db.watchMarks().first).single;
        expect(row.kept, isFalse);
        expect(row.reviewed, isFalse);
      },
    );

    test('restoreMarksBulk writes every row exactly', () async {
      await db.setKept('asset-1', true);

      await db.restoreMarksBulk({
        'asset-1': (kept: false, reviewed: false),
        'asset-2': (kept: true, reviewed: true),
        'asset-3': (kept: false, reviewed: true),
      });

      final rows = {for (final r in await db.watchMarks().first) r.assetId: r};
      expect(rows['asset-1']!.kept, isFalse);
      expect(rows['asset-1']!.reviewed, isFalse);
      expect(rows['asset-2']!.kept, isTrue);
      expect(rows['asset-2']!.reviewed, isTrue);
      expect(rows['asset-3']!.kept, isFalse);
      expect(rows['asset-3']!.reviewed, isTrue);
    });

    test('watchMarks reflects writes as they land', () async {
      final expectation = expectLater(
        db.watchMarks().map((rows) => rows.length),
        emitsInOrder([0, 1, 1]),
      );
      // Lets the stream's initial query complete before writing, so the
      // first emission is genuinely "before" rather than racing the write.
      await Future<void>.delayed(Duration.zero);

      await db.setKept('asset-1', true);
      await db.setKept('asset-1', false);
      await expectation;
    });
  });

  group('review sessions', () {
    test(
      'a brand new session reports isNew and every current Asset as added',
      () async {
        final result = await db.syncSession(
          sourceKey: 'album:1',
          sourceJson: '{"type":"album"}',
          currentAssetIds: {'a', 'b'},
          now: DateTime(2026, 1, 1),
        );

        expect(result.isNew, isTrue);
        expect(result.added, 2);
        expect(result.removed, 0);
        expect(await db.sessionAssetIds('album:1'), {'a', 'b'});
      },
    );

    test('resyncing diffs against what the Session last saw', () async {
      await db.syncSession(
        sourceKey: 'album:1',
        sourceJson: '{}',
        currentAssetIds: {'a', 'b'},
        now: DateTime(2026, 1, 1),
      );

      final result = await db.syncSession(
        sourceKey: 'album:1',
        sourceJson: '{}',
        currentAssetIds: {'b', 'c'},
        now: DateTime(2026, 1, 2),
      );

      expect(result.isNew, isFalse);
      expect(result.added, 1); // c
      expect(result.removed, 1); // a
      expect(await db.sessionAssetIds('album:1'), {'b', 'c'});
    });

    test('resyncing preserves createdAt and bumps lastOpenedAt', () async {
      await db.syncSession(
        sourceKey: 'album:1',
        sourceJson: '{}',
        currentAssetIds: {'a'},
        now: DateTime(2026, 1, 1),
      );

      await db.syncSession(
        sourceKey: 'album:1',
        sourceJson: '{"v":2}',
        currentAssetIds: {'a'},
        now: DateTime(2026, 1, 5),
      );

      final row = await db.sessionRow('album:1');
      expect(row!.createdAt, DateTime(2026, 1, 1));
      expect(row.lastOpenedAt, DateTime(2026, 1, 5));
      expect(row.sourceJson, '{"v":2}');
    });

    test('openSessions excludes an already-executed sourceKey', () async {
      await db.syncSession(
        sourceKey: 'album:1',
        sourceJson: '{}',
        currentAssetIds: {'a'},
        now: DateTime(2026, 1, 1),
      );
      await db.syncSession(
        sourceKey: 'album:2',
        sourceJson: '{}',
        currentAssetIds: {'b'},
        now: DateTime(2026, 1, 1),
      );
      await db.markExecuted('album:1', DateTime(2026, 1, 2));

      final open = await db.openSessions();
      expect(open.map((s) => s.sourceKey), ['album:2']);
    });

    test('openSessions orders newest-opened first', () async {
      await db.syncSession(
        sourceKey: 'album:1',
        sourceJson: '{}',
        currentAssetIds: {'a'},
        now: DateTime(2026, 1, 1),
      );
      await db.syncSession(
        sourceKey: 'album:2',
        sourceJson: '{}',
        currentAssetIds: {'b'},
        now: DateTime(2026, 1, 3),
      );

      final open = await db.openSessions();
      expect(open.map((s) => s.sourceKey), ['album:2', 'album:1']);
    });

    test('abandonSession deletes marks exclusive to it', () async {
      await db.syncSession(
        sourceKey: 'album:1',
        sourceJson: '{}',
        currentAssetIds: {'a'},
        now: DateTime(2026, 1, 1),
      );
      await db.setKept('a', true);

      await db.abandonSession('album:1');

      expect(await db.sessionRow('album:1'), isNull);
      expect(await db.sessionAssetIds('album:1'), isEmpty);
      expect(await db.watchMarks().first, isEmpty);
    });

    test(
      'abandonSession preserves marks still referenced by another open session',
      () async {
        await db.syncSession(
          sourceKey: 'album:1',
          sourceJson: '{}',
          currentAssetIds: {'shared'},
          now: DateTime(2026, 1, 1),
        );
        await db.syncSession(
          sourceKey: 'album:2',
          sourceJson: '{}',
          currentAssetIds: {'shared'},
          now: DateTime(2026, 1, 1),
        );
        await db.setKept('shared', true);

        await db.abandonSession('album:1');

        expect(await db.sessionRow('album:1'), isNull);
        final row = (await db.watchMarks().first).single;
        expect(row.assetId, 'shared');
        expect(row.kept, isTrue);
      },
    );

    test('marksFor returns only the requested rows', () async {
      await db.setKept('a', true);
      await db.setKept('b', true);

      final rows = await db.marksFor({'a'});
      expect(rows.map((r) => r.assetId), ['a']);
    });

    test('marksFor of an empty set returns nothing', () async {
      await db.setKept('a', true);

      expect(await db.marksFor(const {}), isEmpty);
    });
  });

  test('has no column that could hold an API key', () {
    final columns = db.accounts.$columns.map((c) => c.name.toLowerCase());
    expect(columns, isNot(contains('apikey')));
    expect(columns, isNot(contains('api_key')));
    expect(columns, isNot(contains('key')));
    expect(columns, isNot(contains('token')));
    expect(columns, isNot(contains('secret')));
  });
}

AccountRow _account(String id, {DateTime? addedAt}) => AccountRow(
  id: id,
  name: 'Name of $id',
  email: '$id@example.com',
  addedAt: addedAt ?? DateTime(2026, 1, 1),
);
