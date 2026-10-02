import 'package:drift/drift.dart';
import 'package:drift_flutter/drift_flutter.dart';

part 'app_database.g.dart';

/// The configured Immich server and other single-row settings.
class Settings extends Table {
  /// There is one settings row; this pins it.
  IntColumn get id => integer().withDefault(const Constant(0))();

  /// The server's API root, or null before one has been set.
  TextColumn get serverUrl => text().nullable()();

  /// The disk image cache's size budget in bytes, or null to use the
  /// built-in default.
  IntColumn get cacheBudgetBytes => integer().nullable()();

  @override
  Set<Column<Object>> get primaryKey => {id};
}

/// The Accounts this app can act as.
///
/// API keys are deliberately absent: they live in the OS keychain, never here.
@DataClassName('AccountRow')
class Accounts extends Table {
  /// The Immich user id. Also what an Asset's owner is matched against.
  TextColumn get id => text()();

  /// The name Immich reports for the user.
  TextColumn get name => text()();

  TextColumn get email => text()();

  /// A name the Reviewer gave this Account, if they renamed it.
  TextColumn get label => text().nullable()();

  DateTimeColumn get addedAt => dateTime()();

  @override
  Set<Column<Object>> get primaryKey => {id};
}

@DriftDatabase(tables: [Settings, Accounts])
class AppDatabase extends _$AppDatabase {
  AppDatabase([QueryExecutor? executor])
    : super(executor ?? driftDatabase(name: 'immich_selector'));

  @override
  int get schemaVersion => 2;

  @override
  MigrationStrategy get migration => MigrationStrategy(
    onUpgrade: (m, from, to) async {
      if (from < 2) {
        await m.addColumn(settings, settings.cacheBudgetBytes);
      }
    },
  );

  Future<String?> serverUrl() async {
    final row = await select(settings).getSingleOrNull();
    return row?.serverUrl;
  }

  Future<void> setServerUrl(String? url) async {
    final row = await select(settings).getSingleOrNull();
    await into(settings).insertOnConflictUpdate(
      Setting(id: 0, serverUrl: url, cacheBudgetBytes: row?.cacheBudgetBytes),
    );
  }

  Future<int?> cacheBudgetBytes() async {
    final row = await select(settings).getSingleOrNull();
    return row?.cacheBudgetBytes;
  }

  Future<void> setCacheBudgetBytes(int? bytes) async {
    final row = await select(settings).getSingleOrNull();
    await into(settings).insertOnConflictUpdate(
      Setting(id: 0, serverUrl: row?.serverUrl, cacheBudgetBytes: bytes),
    );
  }

  Future<List<AccountRow>> allAccounts() => (select(
    accounts,
  )..orderBy([(a) => OrderingTerm(expression: a.addedAt)])).get();

  Stream<List<AccountRow>> watchAccounts() => (select(
    accounts,
  )..orderBy([(a) => OrderingTerm(expression: a.addedAt)])).watch();

  Future<void> upsertAccount(AccountRow account) =>
      into(accounts).insertOnConflictUpdate(account);

  Future<void> renameAccount(String id, String? label) =>
      (update(accounts)..where((a) => a.id.equals(id))).write(
        AccountsCompanion(label: Value(label)),
      );

  Future<void> deleteAccount(String id) =>
      (delete(accounts)..where((a) => a.id.equals(id))).go();
}
