import 'dart:io';

import 'package:path_provider/path_provider.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';

import '../accounts/accounts_providers.dart';
import '../review/marks_providers.dart';
import '../review/review_session_controller.dart';
import '../sources/source.dart';
import 'execute_plan.dart';
import 'execute_report.dart';
import 'execute_service.dart';

part 'execute_providers.g.dart';

/// Where Execute's report files live - durable, not a purge-able cache like
/// [diskImageCacheProvider]'s directory, so it comes from
/// `getApplicationSupportDirectory` rather than the cache directory.
@Riverpod(keepAlive: true)
Future<Directory> executeReportsDirectory(Ref ref) async {
  final supportDir = await getApplicationSupportDirectory();
  return Directory('${supportDir.path}/reports');
}

/// Every configured Account's id this app actually holds a usable key for -
/// the sole source of truth Execute checks an Owner against to decide
/// Locked, independent of any one Source's own owners list (see
/// [executePlanProvider]'s doc comment and ADR-0005).
@riverpod
Future<Set<String>> accountIdsWithKeys(Ref ref) async {
  final accounts = ref.watch(accountsServiceProvider);
  final allAccounts = await accounts.accounts();
  final ids = <String>{};
  for (final account in allAccounts) {
    if (await accounts.apiKeyFor(account.id) != null) ids.add(account.id);
  }
  return ids;
}

/// Builds the [ExecuteService] this app's one configured server is read
/// through - same "resolve the server URL, build a client" shape
/// [ReviewSession.build] uses, since Execute talks to the same server
/// through the same per-server client pool.
@Riverpod(keepAlive: true)
Future<ExecuteService> executeService(Ref ref) async {
  final accounts = ref.watch(accountsServiceProvider);
  final serverUrl = await accounts.serverUrl();
  if (serverUrl == null) {
    throw StateError('No server configured to execute against.');
  }
  final client = ref.watch(immichClientFactoryProvider)(Uri.parse(serverUrl));
  final reportsDir = await ref.watch(executeReportsDirectoryProvider.future);

  return ExecuteService(
    client: client,
    accounts: accounts,
    marks: ref.watch(marksServiceProvider),
    reportWriter: ExecuteReportWriter(reportsDir),
    db: ref.watch(appDatabaseProvider),
  );
}

/// Execute's full picture of [source]'s Review Set: live, not keepAlive - it
/// recomputes as marks change, same lifetime as [reviewSessionProvider]
/// itself.
///
/// [ExecutePlan.owners]'/[ExecutePlan.lockedEntries]'s Locked detection is
/// checked against [accountIdsWithKeysProvider] rather than
/// [ReviewSessionState.owners] - that list can be incomplete for a Timeline
/// Query whose Stack expansion pulled in a member owned by someone never
/// included in the query's own `accountIds` (ADR-0005). [owners] is still
/// used as the display-name source for the Owners it does cover.
@riverpod
Future<ExecutePlan> executePlan(Ref ref, Source source) async {
  final sessionState = await ref.watch(reviewSessionProvider(source).future);
  final marks = await ref.watch(marksProvider.future);
  final accountIdsWithKeys = await ref.watch(accountIdsWithKeysProvider.future);

  return buildExecutePlan(
    reviewSet: sessionState.reviewSet,
    marks: marks,
    accountIdsWithKeys: accountIdsWithKeys,
    ownersForDisplay: sessionState.owners,
  );
}

/// Where one Execute run against [source] currently stands.
sealed class ExecuteRunPhase {
  const ExecuteRunPhase();
}

/// Nothing has run yet.
class ExecuteRunIdle extends ExecuteRunPhase {
  const ExecuteRunIdle();
}

/// A run is in progress - [done] of [total] Assets handled so far. Also used
/// for Remove from Album, whose progress is the same shape.
class ExecuteRunInProgress extends ExecuteRunPhase {
  const ExecuteRunInProgress({required this.done, required this.total});

  final int done;
  final int total;
}

/// A dry run or real run finished - [ExecuteRunResult.dryRun] tells the
/// screen which.
class ExecuteRunSucceeded extends ExecuteRunPhase {
  const ExecuteRunSucceeded(this.result);

  final ExecuteRunResult result;
}

/// A Remove from Album run finished.
class ExecuteRemoveFromAlbumSucceeded extends ExecuteRunPhase {
  const ExecuteRemoveFromAlbumSucceeded(this.result);

  final RemoveFromAlbumResult result;
}

/// [source] was already executed - the "cannot execute twice" guard tripped
/// before anything was sent to Immich. Kept distinct from
/// [ExecuteRunFailed] so the screen can show when it happened rather than a
/// generic error.
class ExecuteRunAlreadyExecuted extends ExecuteRunPhase {
  const ExecuteRunAlreadyExecuted(this.executedAt);

  final DateTime executedAt;
}

/// The plan still has Unreviewed Assets and the caller didn't opt into
/// treating them as Discard. Kept distinct from [ExecuteRunFailed] so the
/// screen can offer "Review them" / "Treat as Discard" rather than a
/// generic error.
class ExecuteRunBlockedByUnreviewed extends ExecuteRunPhase {
  const ExecuteRunBlockedByUnreviewed(this.count);

  final int count;
}

/// Something else went wrong - a server problem, a missing key, etc.
class ExecuteRunFailed extends ExecuteRunPhase {
  const ExecuteRunFailed(this.error);

  final Object error;
}

/// Drives one Execute run (dry or real) or Remove from Album for [source],
/// publishing progress and outcome as [ExecuteRunPhase].
@riverpod
class ExecuteRunController extends _$ExecuteRunController {
  @override
  ExecuteRunPhase build(Source source) => const ExecuteRunIdle();

  /// Reports what Execute would do, issuing no Immich requests.
  Future<void> runDryRun() =>
      _run(dryRun: true, treatUnreviewedAsDiscard: false);

  /// Deletes every deletable Discard, grouped by Owner (ADR-0002).
  ///
  /// [treatUnreviewedAsDiscard] is the explicit, separate choice the issue
  /// calls for - see [ExecuteRunBlockedByUnreviewed].
  Future<void> runReal({required bool treatUnreviewedAsDiscard}) =>
      _run(dryRun: false, treatUnreviewedAsDiscard: treatUnreviewedAsDiscard);

  Future<void> _run({
    required bool dryRun,
    required bool treatUnreviewedAsDiscard,
  }) async {
    // Set before anything else - including before the first await below -
    // so a double-press of the triggering button can't start a second,
    // concurrent run while this one is still resolving its dependencies.
    if (state is ExecuteRunInProgress) return;
    state = const ExecuteRunInProgress(done: 0, total: 0);

    try {
      final service = await ref.read(executeServiceProvider.future);
      final sessionState = await ref.read(reviewSessionProvider(source).future);
      final accountIdsWithKeys = await ref.read(
        accountIdsWithKeysProvider.future,
      );

      final result = await service.run(
        source: source,
        reviewSet: sessionState.reviewSet,
        accountIdsWithKeys: accountIdsWithKeys,
        ownersForDisplay: sessionState.owners,
        dryRun: dryRun,
        treatUnreviewedAsDiscard: treatUnreviewedAsDiscard,
        onProgress: (done, total) =>
            state = ExecuteRunInProgress(done: done, total: total),
      );
      state = ExecuteRunSucceeded(result);
    } on SourceAlreadyExecuted catch (e) {
      state = ExecuteRunAlreadyExecuted(e.executedAt);
    } on ExecuteBlockedByUnreviewed catch (e) {
      state = ExecuteRunBlockedByUnreviewed(e.count);
    } catch (e) {
      state = ExecuteRunFailed(e);
    }
  }

  /// Detaches every current Discard from [source]'s Album, leaving the
  /// files in their Owners' libraries. Only meaningful for an [AlbumSource].
  Future<void> removeFromAlbum() async {
    if (state is ExecuteRunInProgress) return;
    state = const ExecuteRunInProgress(done: 0, total: 0);

    try {
      if (source is! AlbumSource) {
        throw StateError('Remove from Album only applies to an AlbumSource.');
      }
      final albumSource = source as AlbumSource;
      final album = albumSource.album;
      final service = await ref.read(executeServiceProvider.future);
      final plan = await ref.read(executePlanProvider(source).future);

      final discardEntries = [
        ...plan.lockedEntries,
        for (final entries in plan.deletableByOwner.values) ...entries,
      ];
      final ownerNames = {
        for (final owner in plan.owners) owner.ownerId: owner.displayName,
      };

      final result = await service.removeFromAlbum(
        album: album,
        sourceKey: albumSource.executionKey,
        discardEntries: discardEntries,
        ownerNames: ownerNames,
        onProgress: (done, total) =>
            state = ExecuteRunInProgress(done: done, total: total),
      );
      state = ExecuteRemoveFromAlbumSucceeded(result);
    } catch (e) {
      state = ExecuteRunFailed(e);
    }
  }
}
