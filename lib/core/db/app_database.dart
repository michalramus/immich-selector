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

  /// Whether a video lands muted (#6) or with sound, or null to use the
  /// built-in default (muted).
  BoolColumn get defaultMuted => boolean().nullable()();

  @override
  Set<Column<Object>> get primaryKey => {id};
}

/// One Asset's Keep/Reviewed marks (ADR-0003), keyed by Asset id alone —
/// independent of any one Review Session. Discard is never stored: it is
/// Reviewed without Keep (ADR-0004).
@DataClassName('MarkRow')
class Marks extends Table {
  TextColumn get assetId => text()();
  BoolColumn get kept => boolean().withDefault(const Constant(false))();
  BoolColumn get reviewed => boolean().withDefault(const Constant(false))();

  @override
  Set<Column<Object>> get primaryKey => {assetId};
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

/// Which Sources have already been executed (ADR-0008), keyed by
/// [Source.executionKey] rather than a Session id - #9's Review Sessions
/// table doesn't exist yet, and this guard doesn't need to wait for it.
@DataClassName('ExecutedSourceRow')
class ExecutedSources extends Table {
  TextColumn get sourceKey => text()();
  DateTimeColumn get executedAt => dateTime()();

  @override
  Set<Column<Object>> get primaryKey => {sourceKey};
}

@DriftDatabase(tables: [Settings, Accounts, Marks, ExecutedSources])
class AppDatabase extends _$AppDatabase {
  AppDatabase([QueryExecutor? executor])
    : super(executor ?? driftDatabase(name: 'immich_selector'));

  @override
  int get schemaVersion => 5;

  @override
  MigrationStrategy get migration => MigrationStrategy(
    onUpgrade: (m, from, to) async {
      if (from < 2) {
        await m.addColumn(settings, settings.cacheBudgetBytes);
      }
      if (from < 3) {
        await m.createTable(marks);
      }
      if (from < 4) {
        await m.addColumn(settings, settings.defaultMuted);
      }
      if (from < 5) {
        await m.createTable(executedSources);
      }
    },
  );

  Future<String?> serverUrl() async {
    final row = await select(settings).getSingleOrNull();
    return row?.serverUrl;
  }

  // A plain Companion with only `serverUrl`/`cacheBudgetBytes` set leaves the
  // other column untouched on conflict - no read-modify-write, so two of
  // these racing never lets one clobber the other's just-written value.
  Future<void> setServerUrl(String? url) => into(settings).insertOnConflictUpdate(
    SettingsCompanion(id: const Value(0), serverUrl: Value(url)),
  );

  Future<int?> cacheBudgetBytes() async {
    final row = await select(settings).getSingleOrNull();
    return row?.cacheBudgetBytes;
  }

  Future<void> setCacheBudgetBytes(int? bytes) =>
      into(settings).insertOnConflictUpdate(
        SettingsCompanion(id: const Value(0), cacheBudgetBytes: Value(bytes)),
      );

  Future<bool?> defaultMuted() async {
    final row = await select(settings).getSingleOrNull();
    return row?.defaultMuted;
  }

  Future<void> setDefaultMuted(bool? muted) =>
      into(settings).insertOnConflictUpdate(
        SettingsCompanion(id: const Value(0), defaultMuted: Value(muted)),
      );

  /// When [sourceKey]'s Source was last executed, or null if it never has
  /// been - the "cannot execute twice" guard (ADR-0008).
  Future<DateTime?> executedAtFor(String sourceKey) async {
    final row =
        await (select(
          executedSources,
        )..where((e) => e.sourceKey.equals(sourceKey))).getSingleOrNull();
    return row?.executedAt;
  }

  Future<void> markExecuted(String sourceKey, DateTime executedAt) =>
      into(executedSources).insertOnConflictUpdate(
        ExecutedSourcesCompanion(
          sourceKey: Value(sourceKey),
          executedAt: Value(executedAt),
        ),
      );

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

  Stream<List<MarkRow>> watchMarks() => select(marks).watch();

  // Each of these is a single conflict-aware upsert — no read-modify-write —
  // matching the Settings pattern above. `Value.absent()` on a column leaves
  // whatever is already stored untouched rather than overwriting it.
  Future<void> setKept(String assetId, bool kept) => into(marks).insertOnConflictUpdate(
    MarksCompanion(
      assetId: Value(assetId),
      kept: Value(kept),
      reviewed: kept ? const Value(true) : const Value.absent(),
    ),
  );

  Future<void> markReviewed(String assetId) => into(marks).insertOnConflictUpdate(
    MarksCompanion(assetId: Value(assetId), reviewed: const Value(true)),
  );

  Future<void> restoreMark(String assetId, {required bool kept, required bool reviewed}) =>
      into(marks).insertOnConflictUpdate(
        MarksCompanion(assetId: Value(assetId), kept: Value(kept), reviewed: Value(reviewed)),
      );

  /// Writes every row in one transaction, so a bulk apply or undo is atomic
  /// at the DB layer rather than leaving some Assets written and others not
  /// if a write mid-batch failed.
  Future<void> restoreMarksBulk(Map<String, ({bool kept, bool reviewed})> rows) =>
      transaction(() async {
        for (final entry in rows.entries) {
          await restoreMark(entry.key, kept: entry.value.kept, reviewed: entry.value.reviewed);
        }
      });
}
