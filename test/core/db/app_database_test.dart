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

  test('opens at the current schema version', () {
    expect(db.schemaVersion, 2);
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
