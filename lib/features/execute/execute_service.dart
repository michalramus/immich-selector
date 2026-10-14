import 'dart:io';
import 'dart:math';

import '../../core/db/app_database.dart';
import '../../core/immich/immich_client.dart';
import '../../core/immich/immich_failure.dart';
import '../accounts/accounts_service.dart';
import '../review/marks_service.dart';
import '../review/review_set.dart';
import '../sources/album.dart';
import '../sources/source.dart';
import 'execute_plan.dart';
import 'execute_report.dart';

/// How many Asset ids one `deleteAssets`/`removeAssetsFromAlbum` call carries
/// (ADR-0002).
const executeBatchSize = 100;

/// Thrown by [ExecuteService.run] when [Source.executionKey] already has an
/// [AppDatabase.executedAtFor] - the "cannot execute twice" guard. Thrown
/// before anything is written or sent to Immich.
class SourceAlreadyExecuted implements Exception {
  const SourceAlreadyExecuted(this.sourceKey, this.executedAt);

  final String sourceKey;
  final DateTime executedAt;

  @override
  String toString() =>
      'SourceAlreadyExecuted: "$sourceKey" was already executed at $executedAt';
}

/// Thrown by [ExecuteService.run] when the plan still has Unreviewed Assets
/// and the caller didn't pass `treatUnreviewedAsDiscard: true`.
class ExecuteBlockedByUnreviewed implements Exception {
  const ExecuteBlockedByUnreviewed(this.count);

  final int count;

  @override
  String toString() =>
      'ExecuteBlockedByUnreviewed: $count Asset(s) still Unreviewed';
}

/// What one [ExecuteService.run] call did, or would do.
class ExecuteRunResult {
  const ExecuteRunResult({
    required this.dryRun,
    required this.deleted,
    required this.failed,
    required this.locked,
    required this.report,
    required this.reportFile,
  });

  final bool dryRun;
  final int deleted;
  final int failed;
  final int locked;
  final ExecuteReport report;
  final File reportFile;
}

/// What one [ExecuteService.removeFromAlbum] call did.
class RemoveFromAlbumResult {
  const RemoveFromAlbumResult({
    required this.removed,
    required this.failed,
    required this.report,
    required this.reportFile,
  });

  final int removed;
  final int failed;
  final ExecuteReport report;
  final File reportFile;
}

/// Carries out an Execute run (dry or real) and Remove from Album -
/// everything in the issue that actually writes to Immich.
class ExecuteService {
  ExecuteService({
    required ImmichClient client,
    required AccountsService accounts,
    required MarksService marks,
    required ExecuteReportWriter reportWriter,
    required AppDatabase db,
  }) : _client = client,
       _accounts = accounts,
       _marks = marks,
       _reportWriter = reportWriter,
       _db = db;

  final ImmichClient _client;
  final AccountsService _accounts;
  final MarksService _marks;
  final ExecuteReportWriter _reportWriter;
  final AppDatabase _db;

  /// Dry run or real: builds the plan, writes the "before" report, and -
  /// for a real run - deletes every deletable Discard grouped by Owner
  /// (ADR-0002), rewrites the report with final outcomes, and marks
  /// [source] executed.
  ///
  /// [treatUnreviewedAsDiscard] is the explicit, separate choice the issue
  /// calls for: false (the default) leaves any Unreviewed Asset blocking
  /// the run via [ExecuteBlockedByUnreviewed]; true actually marks them
  /// Reviewed first (via [MarksService.markSelectionReviewed] - a real mark
  /// change, not a UI-only override) before the plan is (re)built and the
  /// run proceeds.
  Future<ExecuteRunResult> run({
    required Source source,
    required ReviewSet reviewSet,
    required Set<String> accountIdsWithKeys,
    required List<Owner> ownersForDisplay,
    required bool dryRun,
    bool treatUnreviewedAsDiscard = false,
    void Function(int done, int total)? onProgress,
  }) async {
    if (!dryRun) {
      final executedAt = await _db.executedAtFor(source.executionKey);
      if (executedAt != null) {
        throw SourceAlreadyExecuted(source.executionKey, executedAt);
      }
    }

    var plan = _buildPlan(reviewSet, accountIdsWithKeys, ownersForDisplay);

    // The Unreviewed block guards the real, irreversible run only - a dry
    // run is the trust-building preview the issue calls for ("reports
    // exactly what would be deleted and changes nothing"), so it must stay
    // available regardless of how much reviewing is left; it simply shows
    // those Assets as still-Unreviewed in the report, deleting none of them.
    if (!dryRun && plan.hasUnreviewed) {
      if (!treatUnreviewedAsDiscard) {
        throw ExecuteBlockedByUnreviewed(plan.unreviewed);
      }
      await _marks.markSelectionReviewed([
        for (final entry in plan.unreviewedEntries) entry.assetId,
      ]);
      plan = _buildPlan(reviewSet, accountIdsWithKeys, ownersForDisplay);
    }

    final ownerNames = {
      for (final owner in plan.owners) owner.ownerId: owner.displayName,
    };
    final now = DateTime.now();
    final fileName = ExecuteReportWriter.fileNameFor(source.executionKey, now);

    var entries = [
      for (final entry in plan.lockedEntries)
        _entryFor(entry, ownerNames, ExecuteOutcome.locked),
      for (final ownerEntries in plan.deletableByOwner.values)
        for (final entry in ownerEntries)
          _entryFor(
            entry,
            ownerNames,
            dryRun ? ExecuteOutcome.wouldDelete : ExecuteOutcome.pending,
          ),
    ];

    var report = ExecuteReport(
      generatedAt: now,
      sourceTitle: source.title,
      sourceKey: source.executionKey,
      dryRun: dryRun,
      entries: entries,
    );
    var reportFile = await _reportWriter.write(report, fileName);

    if (dryRun) {
      return ExecuteRunResult(
        dryRun: true,
        deleted: 0,
        failed: 0,
        locked: plan.locked,
        report: report,
        reportFile: reportFile,
      );
    }

    final totalToDelete = plan.deletableByOwner.values.fold<int>(
      0,
      (sum, group) => sum + group.length,
    );
    var done = 0;
    final outcomeByAssetId = <String, (ExecuteOutcome, String?)>{};

    for (final MapEntry(key: ownerId, value: ownerEntries)
        in plan.deletableByOwner.entries) {
      final assetIds = [for (final entry in ownerEntries) entry.assetId];
      final apiKey = await _accounts.apiKeyFor(ownerId);
      if (apiKey == null) {
        // accountIdsWithKeys said this Owner had a key when the plan was
        // built; a key vanishing between then and now (Account removed
        // mid-run) is the only way this is reached.
        for (final id in assetIds) {
          outcomeByAssetId[id] = (
            ExecuteOutcome.failed,
            'No Account key available',
          );
        }
        done += assetIds.length;
        onProgress?.call(done, totalToDelete);
        continue;
      }

      for (var i = 0; i < assetIds.length; i += executeBatchSize) {
        final batch = assetIds.sublist(
          i,
          min(i + executeBatchSize, assetIds.length),
        );
        try {
          await _client.deleteAssets(apiKey: apiKey, assetIds: batch);
          for (final id in batch) {
            outcomeByAssetId[id] = (ExecuteOutcome.deleted, null);
          }
        } on ApiKeyRejected catch (e) {
          // Batch-wide/systemic, not one bad Asset - every individual retry
          // would fail identically, so attribute the whole batch at once
          // instead of spending up to 100 doomed extra requests on it.
          for (final id in batch) {
            outcomeByAssetId[id] = (ExecuteOutcome.failed, _reasonFor(e));
          }
        } on ServerUnreachable catch (e) {
          for (final id in batch) {
            outcomeByAssetId[id] = (ExecuteOutcome.failed, _reasonFor(e));
          }
        } catch (_) {
          // One rejected Asset must not waste the other 99 in this batch -
          // retry Asset by Asset so each failure is attributed individually.
          for (final id in batch) {
            try {
              await _client.deleteAssets(apiKey: apiKey, assetIds: [id]);
              outcomeByAssetId[id] = (ExecuteOutcome.deleted, null);
            } catch (e) {
              outcomeByAssetId[id] = (ExecuteOutcome.failed, _reasonFor(e));
            }
          }
        }
        done += batch.length;
        onProgress?.call(done, totalToDelete);
      }
    }

    entries = [
      for (final entry in entries)
        if (outcomeByAssetId[entry.assetId] case (final outcome, final reason)?)
          entry.withOutcome(outcome, failureReason: reason)
        else
          entry,
    ];

    report = report.withEntries(entries);
    reportFile = await _reportWriter.write(report, fileName);

    final deletedCount = entries
        .where((e) => e.outcome == ExecuteOutcome.deleted)
        .length;
    // A run that completed with some per-Asset failures still happened - it
    // is marked executed regardless, with failures reported individually.
    // But a run that deleted nothing at all (server unreachable throughout,
    // or every Discard was Locked) changed nothing on Immich's side, so
    // there is nothing here worth permanently blocking a retry over - the
    // Reviewer is likely about to go fix the server/key and try again.
    if (deletedCount > 0) {
      await _db.markExecuted(source.executionKey, now);
    }

    return ExecuteRunResult(
      dryRun: false,
      deleted: deletedCount,
      failed: entries.where((e) => e.outcome == ExecuteOutcome.failed).length,
      locked: plan.locked,
      report: report,
      reportFile: reportFile,
    );
  }

  /// Detaches [discardEntries] from [album] using its own `viewingAccountId`
  /// key - one call, not a per-Owner fan-out: Immich's album-membership
  /// permission is per-Album, not per-Asset-Owner, which is why this
  /// endpoint (and its per-id response) differs from [run]'s delete path in
  /// the first place. Not gated by the Unreviewed block or the executed
  /// guard - this is the explicitly separate, non-destructive path.
  Future<RemoveFromAlbumResult> removeFromAlbum({
    required Album album,
    required String sourceKey,
    required List<ReviewEntry> discardEntries,
    Map<String, String> ownerNames = const {},
    void Function(int done, int total)? onProgress,
  }) async {
    final apiKey = await _accounts.apiKeyFor(album.viewingAccountId);
    if (apiKey == null) {
      throw StateError('No key for Album "${album.name}"\'s viewing Account.');
    }

    final now = DateTime.now();
    final fileName = ExecuteReportWriter.fileNameFor('$sourceKey:remove', now);

    // Keyed by assetId, not a plain list, so a later batch's result can
    // update one entry in place - needed for the before/after rewrite below.
    final entryById = {
      for (final entry in discardEntries)
        entry.assetId: ExecuteReportEntry(
          assetId: entry.assetId,
          ownerId: entry.ownerId,
          ownerName: ownerNames[entry.ownerId] ?? entry.ownerId,
          filename: entry.filename,
          capturedAt: entry.capturedAt,
          outcome: ExecuteOutcome.pending,
        ),
    };

    var report = ExecuteReport(
      generatedAt: now,
      sourceTitle: album.name,
      sourceKey: sourceKey,
      dryRun: false,
      entries: entryById.values.toList(),
    );
    var reportFile = await _reportWriter.write(report, fileName);

    var done = 0;
    final total = discardEntries.length;
    for (var i = 0; i < discardEntries.length; i += executeBatchSize) {
      final batch = discardEntries.sublist(
        i,
        min(i + executeBatchSize, discardEntries.length),
      );
      try {
        final results = await _client.removeAssetsFromAlbum(
          apiKey: apiKey,
          albumId: album.id,
          assetIds: [for (final entry in batch) entry.assetId],
        );
        for (final result in results) {
          final entry = entryById[result.id];
          if (entry == null) {
            // Immich named an id outside the batch we just sent - nothing
            // here to attribute it to.
            continue;
          }
          entryById[result.id] = entry.withOutcome(
            result.success
                ? ExecuteOutcome.removedFromAlbum
                : ExecuteOutcome.failed,
            failureReason: result.success
                ? null
                : (result.errorMessage ?? result.error),
          );
        }
      } catch (e) {
        // One bad batch (dropped connection, revoked key) must not lose the
        // record of every other batch. Unlike run()'s delete path this has
        // nothing per-id to retry against - a successful call already
        // reports success/error per id, so a thrown batch is attributed to
        // every Asset in it directly.
        final reason = _reasonFor(e);
        for (final entry in batch) {
          entryById[entry.assetId] = entryById[entry.assetId]!.withOutcome(
            ExecuteOutcome.failed,
            failureReason: reason,
          );
        }
      }
      done += batch.length;
      onProgress?.call(done, total);
    }

    final entries = entryById.values.toList();
    report = report.withEntries(entries);
    reportFile = await _reportWriter.write(report, fileName);

    return RemoveFromAlbumResult(
      removed: entries
          .where((e) => e.outcome == ExecuteOutcome.removedFromAlbum)
          .length,
      failed: entries.where((e) => e.outcome == ExecuteOutcome.failed).length,
      report: report,
      reportFile: reportFile,
    );
  }

  ExecutePlan _buildPlan(
    ReviewSet reviewSet,
    Set<String> accountIdsWithKeys,
    List<Owner> ownersForDisplay,
  ) => buildExecutePlan(
    reviewSet: reviewSet,
    marks: {
      for (final entry in reviewSet.entries)
        entry.assetId: _marks.stateOf(entry.assetId),
    },
    accountIdsWithKeys: accountIdsWithKeys,
    ownersForDisplay: ownersForDisplay,
  );

  ExecuteReportEntry _entryFor(
    ReviewEntry entry,
    Map<String, String> ownerNames,
    ExecuteOutcome outcome,
  ) => ExecuteReportEntry(
    assetId: entry.assetId,
    ownerId: entry.ownerId,
    ownerName: ownerNames[entry.ownerId] ?? entry.ownerId,
    filename: entry.filename,
    capturedAt: entry.capturedAt,
    outcome: outcome,
  );

  String _reasonFor(Object error) =>
      error is ImmichFailure ? error.message : error.toString();
}
