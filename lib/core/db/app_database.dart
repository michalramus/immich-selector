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

/// One persisted Review Session (#9), keyed by Source identity (ADR-0008's
/// [Source.executionKey]) rather than a surrogate id — resuming means
/// reopening the Session for the same Source, not creating a new one.
@DataClassName('ReviewSessionRow')
class ReviewSessions extends Table {
  TextColumn get sourceKey => text()();

  /// The Source's own definition (an `AlbumSource` or `TimelineQuerySource`),
  /// JSON-encoded, so resuming reconstructs it without re-browsing — "the
  /// stored Source is its definition, not its results" (CONTEXT.md).
  TextColumn get sourceJson => text()();

  DateTimeColumn get createdAt => dateTime()();
  DateTimeColumn get lastOpenedAt => dateTime()();

  @override
  Set<Column<Object>> get primaryKey => {sourceKey};
}

/// Which Assets a Session last saw — membership only, never Keep/Reviewed
/// state (that stays in [Marks], global per ADR-0003: Keep is a property of
/// the Asset, not of one particular pass over it). Diffed against a fresh
/// fetch on every resume (#9).
@DataClassName('SessionAssetRow')
class SessionAssets extends Table {
  TextColumn get sourceKey => text()();
  TextColumn get assetId => text()();

  @override
  Set<Column<Object>> get primaryKey => {sourceKey, assetId};
}

/// What changed between a Session's last-seen membership and a fresh fetch
/// (#9) - the banner "N new, M gone" is built straight from this.
class SessionSyncResult {
  const SessionSyncResult({
    required this.added,
    required this.removed,
    required this.isNew,
  });

  final int added;
  final int removed;

  /// True when [sourceKey] had no prior [ReviewSessions] row - a brand new
  /// Session, where every current Asset is trivially "added" and showing
  /// that as a diff banner would be meaningless.
  final bool isNew;
}

@DriftDatabase(
  tables: [
    Settings,
    Accounts,
    Marks,
    ExecutedSources,
    ReviewSessions,
    SessionAssets,
  ],
)
class AppDatabase extends _$AppDatabase {
  AppDatabase([QueryExecutor? executor])
    : super(executor ?? driftDatabase(name: 'immich_selector'));

  @override
  int get schemaVersion => 6;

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
      if (from < 6) {
        await m.createTable(reviewSessions);
        await m.createTable(sessionAssets);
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
  Future<void> setServerUrl(String? url) => into(settings)
      .insertOnConflictUpdate(
        SettingsCompanion(id: const Value(0), serverUrl: Value(url)),
      );

  Future<int?> cacheBudgetBytes() async {
    final row = await select(settings).getSingleOrNull();
    return row?.cacheBudgetBytes;
  }

  Future<void> setCacheBudgetBytes(int? bytes) => into(settings)
      .insertOnConflictUpdate(
        SettingsCompanion(id: const Value(0), cacheBudgetBytes: Value(bytes)),
      );

  Future<bool?> defaultMuted() async {
    final row = await select(settings).getSingleOrNull();
    return row?.defaultMuted;
  }

  Future<void> setDefaultMuted(bool? muted) => into(settings)
      .insertOnConflictUpdate(
        SettingsCompanion(id: const Value(0), defaultMuted: Value(muted)),
      );

  /// When [sourceKey]'s Source was last executed, or null if it never has
  /// been - the "cannot execute twice" guard (ADR-0008).
  Future<DateTime?> executedAtFor(String sourceKey) async {
    final row = await (select(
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
  Future<void> setKept(String assetId, bool kept) =>
      into(marks).insertOnConflictUpdate(
        MarksCompanion(
          assetId: Value(assetId),
          kept: Value(kept),
          reviewed: kept ? const Value(true) : const Value.absent(),
        ),
      );

  Future<void> markReviewed(String assetId) => into(marks)
      .insertOnConflictUpdate(
        MarksCompanion(assetId: Value(assetId), reviewed: const Value(true)),
      );

  Future<void> restoreMark(
    String assetId, {
    required bool kept,
    required bool reviewed,
  }) => into(marks).insertOnConflictUpdate(
    MarksCompanion(
      assetId: Value(assetId),
      kept: Value(kept),
      reviewed: Value(reviewed),
    ),
  );

  /// Writes every row in one transaction, so a bulk apply or undo is atomic
  /// at the DB layer rather than leaving some Assets written and others not
  /// if a write mid-batch failed.
  Future<void> restoreMarksBulk(
    Map<String, ({bool kept, bool reviewed})> rows,
  ) => transaction(() async {
    for (final entry in rows.entries) {
      await restoreMark(
        entry.key,
        kept: entry.value.kept,
        reviewed: entry.value.reviewed,
      );
    }
  });

  /// The Marks rows for exactly [assetIds] - narrower than [watchMarks] for
  /// callers (the Sessions list) that only need a handful of Assets' state,
  /// not every Mark ever written.
  Future<List<MarkRow>> marksFor(Set<String> assetIds) {
    if (assetIds.isEmpty) return Future.value(const []);
    return (select(marks)..where((m) => m.assetId.isIn(assetIds))).get();
  }

  /// Every open Review Session - one not yet executed (ADR-0008) - newest
  /// [ReviewSessionRow.lastOpenedAt] first, for the launch list (#9).
  Future<List<ReviewSessionRow>> openSessions() async {
    final executedKeys = (await select(
      executedSources,
    ).get()).map((e) => e.sourceKey).toSet();
    final rows =
        await (select(reviewSessions)..orderBy([
              (s) => OrderingTerm(
                expression: s.lastOpenedAt,
                mode: OrderingMode.desc,
              ),
            ]))
            .get();
    return rows.where((r) => !executedKeys.contains(r.sourceKey)).toList();
  }

  Future<ReviewSessionRow?> sessionRow(String sourceKey) => (select(
    reviewSessions,
  )..where((s) => s.sourceKey.equals(sourceKey))).getSingleOrNull();

  Future<Set<String>> sessionAssetIds(String sourceKey) async {
    final rows = await (select(
      sessionAssets,
    )..where((t) => t.sourceKey.equals(sourceKey))).get();
    return rows.map((r) => r.assetId).toSet();
  }

  /// Diffs [currentAssetIds] - a fresh fetch of [sourceKey]'s Source - against
  /// what it last saw, records the result as the new membership, and upserts
  /// the Session row itself (creating it on a first open, preserving its
  /// original [ReviewSessionRow.createdAt] on every later resync). One
  /// transaction: a Session's row and its membership never drift apart from
  /// a write that landed only half of it.
  ///
  /// Never touches [Marks] - a dropped Asset's mark is simply orphaned until
  /// either it reappears in some Session's membership or [abandonSession]
  /// reaps it.
  Future<SessionSyncResult> syncSession({
    required String sourceKey,
    required String sourceJson,
    required Set<String> currentAssetIds,
    required DateTime now,
  }) => transaction(() async {
    final existing = await sessionRow(sourceKey);
    final priorIds = existing == null
        ? const <String>{}
        : await sessionAssetIds(sourceKey);

    final added = currentAssetIds.difference(priorIds);
    final removed = priorIds.difference(currentAssetIds);

    await into(reviewSessions).insertOnConflictUpdate(
      ReviewSessionsCompanion(
        sourceKey: Value(sourceKey),
        sourceJson: Value(sourceJson),
        createdAt: Value(existing?.createdAt ?? now),
        lastOpenedAt: Value(now),
      ),
    );

    if (removed.isNotEmpty) {
      await (delete(sessionAssets)..where(
            (t) => t.sourceKey.equals(sourceKey) & t.assetId.isIn(removed),
          ))
          .go();
    }
    if (added.isNotEmpty) {
      await batch(
        (b) => b.insertAll(sessionAssets, [
          for (final assetId in added)
            SessionAssetsCompanion.insert(
              sourceKey: sourceKey,
              assetId: assetId,
            ),
        ]),
      );
    }

    return SessionSyncResult(
      added: added.length,
      removed: removed.length,
      isNew: existing == null,
    );
  });

  /// Abandons [sourceKey]'s Session: drops its row and membership, then
  /// deletes every Mark it leaves with no other open Session still
  /// referencing it - "a pass I regret leaves nothing behind" without
  /// corrupting a different, still-open Session that happens to share an
  /// Asset (several Sessions must coexist without interfering, #9).
  Future<void> abandonSession(String sourceKey) => transaction(() async {
    final ids = await sessionAssetIds(sourceKey);
    await (delete(
      sessionAssets,
    )..where((t) => t.sourceKey.equals(sourceKey))).go();
    await (delete(
      reviewSessions,
    )..where((s) => s.sourceKey.equals(sourceKey))).go();

    if (ids.isEmpty) return;
    final stillReferenced =
        await (selectOnly(sessionAssets, distinct: true)
              ..addColumns([sessionAssets.assetId])
              ..where(sessionAssets.assetId.isIn(ids)))
            .map((row) => row.read(sessionAssets.assetId)!)
            .get();
    final orphaned = ids.difference(stillReferenced.toSet());
    if (orphaned.isEmpty) return;
    await (delete(marks)..where((m) => m.assetId.isIn(orphaned))).go();
  });
}
