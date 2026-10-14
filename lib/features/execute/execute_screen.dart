import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../sources/source.dart';
import 'execute_plan.dart';
import 'execute_providers.dart';
import 'execute_report.dart';
import 'execute_service.dart';
import 'reveal_in_file_manager.dart';

/// `cmd+↵` from the Review screen: shows what Execute would do - Keep/
/// Discard/Unreviewed/Locked, broken down by Owner - and carries out a dry
/// run, a real run, or a Remove from Album, each its own explicit,
/// separately-confirmed action (CONTEXT.md).
class ExecuteScreen extends ConsumerStatefulWidget {
  const ExecuteScreen({super.key, required this.source});

  final Source source;

  @override
  ConsumerState<ExecuteScreen> createState() => _ExecuteScreenState();
}

class _ExecuteScreenState extends ConsumerState<ExecuteScreen> {
  /// Set only by the explicit "Treat as Discard" button - never implied by
  /// anything else, matching the issue's "explicit, separate choice" wording.
  bool _treatUnreviewedAsDiscard = false;

  @override
  Widget build(BuildContext context) {
    final source = widget.source;
    final planAsync = ref.watch(executePlanProvider(source));
    final phase = ref.watch(executeRunControllerProvider(source));
    final notifier = ref.read(executeRunControllerProvider(source).notifier);

    return Scaffold(
      appBar: AppBar(title: Text('Execute: ${source.title}')),
      body: switch (planAsync) {
        AsyncError(:final error) => Center(child: Text('$error')),
        AsyncData(:final value) => _ExecuteBody(
          source: source,
          plan: value,
          phase: phase,
          notifier: notifier,
          treatUnreviewedAsDiscard: _treatUnreviewedAsDiscard,
          onTreatUnreviewedAsDiscard: () =>
              setState(() => _treatUnreviewedAsDiscard = true),
        ),
        _ => const Center(child: CircularProgressIndicator()),
      },
    );
  }
}

class _ExecuteBody extends StatelessWidget {
  const _ExecuteBody({
    required this.source,
    required this.plan,
    required this.phase,
    required this.notifier,
    required this.treatUnreviewedAsDiscard,
    required this.onTreatUnreviewedAsDiscard,
  });

  final Source source;
  final ExecutePlan plan;
  final ExecuteRunPhase phase;
  final ExecuteRunController notifier;
  final bool treatUnreviewedAsDiscard;
  final VoidCallback onTreatUnreviewedAsDiscard;

  bool get _running => phase is ExecuteRunInProgress;

  /// Once a real (non-dry) run has succeeded, or the executed-guard says it
  /// already has, Execute must stay permanently blocked for this screen
  /// instance - "the Session is marked executed and cannot be executed
  /// again" - without waiting for a page reload to find out.
  bool get _alreadyExecuted => switch (phase) {
    ExecuteRunAlreadyExecuted() => true,
    ExecuteRunSucceeded(result: final result) => !result.dryRun,
    _ => false,
  };

  bool get _canExecute =>
      !_running &&
      !_alreadyExecuted &&
      (!plan.hasUnreviewed || treatUnreviewedAsDiscard);

  /// What a real run will actually act on once `treatUnreviewedAsDiscard` is
  /// true - [ExecuteService.run] promotes every Unreviewed entry to Discard
  /// itself, after this screen's confirm dialog is already showing, so every
  /// count displayed here (including the dialog's) must preview that
  /// promotion rather than the raw, pre-promotion [plan] - otherwise the
  /// dialog understates what's about to be deleted.
  ExecutePlan get _effectivePlan =>
      treatUnreviewedAsDiscard ? withUnreviewedTreatedAsDiscard(plan) : plan;

  @override
  Widget build(BuildContext context) {
    final effectivePlan = _effectivePlan;
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        _TotalsRow(plan: effectivePlan),
        const SizedBox(height: 16),
        Text('By Owner', style: Theme.of(context).textTheme.titleMedium),
        const SizedBox(height: 8),
        for (final owner in effectivePlan.owners) _OwnerRow(owner: owner),
        const SizedBox(height: 16),
        if (plan.hasUnreviewed)
          _UnreviewedBanner(
            count: plan.unreviewed,
            treated: treatUnreviewedAsDiscard,
            onReview: () => Navigator.of(context).pop(),
            onTreatAsDiscard: onTreatUnreviewedAsDiscard,
          ),
        if (phase case ExecuteRunBlockedByUnreviewed(count: final count))
          _UnreviewedBanner(
            count: count,
            treated: treatUnreviewedAsDiscard,
            onReview: () => Navigator.of(context).pop(),
            onTreatAsDiscard: onTreatUnreviewedAsDiscard,
          ),
        if (phase case ExecuteRunAlreadyExecuted(executedAt: final at))
          Padding(
            padding: const EdgeInsets.only(bottom: 16),
            child: Text(
              'This Session was already executed at $at - it cannot be '
              'executed again.',
              key: const Key('execute-already-executed-message'),
            ),
          ),
        const SizedBox(height: 16),
        Wrap(
          spacing: 12,
          runSpacing: 12,
          children: [
            FilledButton.tonal(
              key: const Key('execute-dry-run-button'),
              onPressed: _running ? null : notifier.runDryRun,
              child: const Text('Dry Run'),
            ),
            FilledButton(
              key: const Key('execute-run-button'),
              onPressed: _canExecute ? () => _confirmAndExecute(context) : null,
              style: FilledButton.styleFrom(
                backgroundColor: Theme.of(context).colorScheme.error,
              ),
              child: const Text('Execute'),
            ),
            if (source is AlbumSource)
              OutlinedButton(
                key: const Key('execute-remove-from-album-button'),
                onPressed: _running
                    ? null
                    : () => _confirmAndRemoveFromAlbum(context),
                child: const Text('Remove from Album'),
              ),
          ],
        ),
        const SizedBox(height: 24),
        if (_running) _ProgressSection(phase: phase as ExecuteRunInProgress),
        if (phase case ExecuteRunSucceeded(result: final result))
          _RunResultSection(result: result),
        if (phase case ExecuteRemoveFromAlbumSucceeded(result: final result))
          _RemoveFromAlbumResultSection(result: result),
        if (phase case ExecuteRunFailed(error: final error))
          Text(
            '$error',
            key: const Key('execute-run-failed-message'),
            style: TextStyle(color: Theme.of(context).colorScheme.error),
          ),
      ],
    );
  }

  Future<void> _confirmAndExecute(BuildContext context) async {
    final effectivePlan = _effectivePlan;
    final deletable = effectivePlan.discarded - effectivePlan.locked;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        key: const Key('execute-confirm-dialog'),
        title: const Text('Execute?'),
        content: Text(
          'This moves $deletable Asset(s) to Trash across '
          '${effectivePlan.owners.where((o) => o.hasAccount && o.discarded > 0).length} '
          "Owner(s), each using that Owner's own Account. This cannot be "
          'undone from within this app.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            key: const Key('execute-confirm-button'),
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('Execute'),
          ),
        ],
      ),
    );
    if (confirmed ?? false) {
      await notifier.runReal(
        treatUnreviewedAsDiscard: treatUnreviewedAsDiscard,
      );
    }
  }

  Future<void> _confirmAndRemoveFromAlbum(BuildContext context) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        key: const Key('execute-remove-from-album-confirm-dialog'),
        title: const Text('Remove from Album?'),
        content: Text(
          'This detaches ${plan.discarded} Discard(s) from "${source.title}". '
          "Files stay in their Owners' libraries - nothing is deleted.",
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            key: const Key('execute-remove-from-album-confirm-button'),
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('Remove from Album'),
          ),
        ],
      ),
    );
    if (confirmed ?? false) {
      await notifier.removeFromAlbum();
    }
  }
}

class _TotalsRow extends StatelessWidget {
  const _TotalsRow({required this.plan});

  final ExecutePlan plan;

  @override
  Widget build(BuildContext context) => Wrap(
    spacing: 16,
    runSpacing: 8,
    children: [
      _StatChip(label: 'Keep', value: plan.kept),
      _StatChip(label: 'Discard', value: plan.discarded),
      _StatChip(label: 'Unreviewed', value: plan.unreviewed),
      _StatChip(label: 'Locked', value: plan.locked),
    ],
  );
}

class _StatChip extends StatelessWidget {
  const _StatChip({required this.label, required this.value});

  final String label;
  final int value;

  @override
  Widget build(BuildContext context) =>
      Chip(key: Key('execute-total-$label'), label: Text('$label: $value'));
}

class _OwnerRow extends StatelessWidget {
  const _OwnerRow({required this.owner});

  final OwnerPlanBreakdown owner;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 4),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          owner.displayName,
          style: owner.hasAccount
              ? null
              : TextStyle(color: Theme.of(context).colorScheme.error),
        ),
        Wrap(
          spacing: 12,
          children: [
            Text('Keep: ${owner.kept}'),
            Text('Discard: ${owner.discarded}'),
            Text('Unreviewed: ${owner.unreviewed}'),
            if (!owner.hasAccount)
              Text(
                'Locked - no Account key',
                key: Key('execute-locked-owner-${owner.ownerId}'),
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
          ],
        ),
      ],
    ),
  );
}

/// Unmissable while anything is Unreviewed - same principle as the Album
/// browser's locked-owner warning: shown plainly in the body, not hidden
/// behind a tooltip, since the Reviewer needs to see it before Execute
/// could ever run.
class _UnreviewedBanner extends StatelessWidget {
  const _UnreviewedBanner({
    required this.count,
    required this.treated,
    required this.onReview,
    required this.onTreatAsDiscard,
  });

  final int count;
  final bool treated;
  final VoidCallback onReview;
  final VoidCallback onTreatAsDiscard;

  @override
  Widget build(BuildContext context) => Container(
    key: const Key('execute-unreviewed-banner'),
    padding: const EdgeInsets.all(12),
    margin: const EdgeInsets.only(bottom: 16),
    decoration: BoxDecoration(
      color: Theme.of(context).colorScheme.errorContainer,
      borderRadius: BorderRadius.circular(8),
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          '$count Asset(s) are still Unreviewed. Execute is blocked until '
          'you review them, or explicitly treat all of them as Discard.',
          style: TextStyle(
            color: Theme.of(context).colorScheme.onErrorContainer,
          ),
        ),
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          children: [
            OutlinedButton(
              key: const Key('execute-review-unreviewed-button'),
              onPressed: onReview,
              child: const Text('Review them'),
            ),
            OutlinedButton(
              key: const Key('execute-treat-unreviewed-as-discard-button'),
              onPressed: treated ? null : onTreatAsDiscard,
              child: Text(
                treated ? 'Will treat as Discard' : 'Treat as Discard',
              ),
            ),
          ],
        ),
      ],
    ),
  );
}

class _ProgressSection extends StatelessWidget {
  const _ProgressSection({required this.phase});

  final ExecuteRunInProgress phase;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      LinearProgressIndicator(
        key: const Key('execute-progress'),
        value: phase.total == 0 ? null : phase.done / phase.total,
      ),
      const SizedBox(height: 4),
      Text('${phase.done} / ${phase.total}'),
    ],
  );
}

class _RunResultSection extends StatelessWidget {
  const _RunResultSection({required this.result});

  final ExecuteRunResult result;

  @override
  Widget build(BuildContext context) {
    final failures = result.report.entries
        .where((e) => e.outcome == ExecuteOutcome.failed)
        .toList();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      key: const Key('execute-result-section'),
      children: [
        Text(
          result.dryRun
              ? 'Dry run: would delete ${result.report.entries.where((e) => e.outcome == ExecuteOutcome.wouldDelete).length}, '
                    '${result.locked} Locked'
              : 'Executed: deleted ${result.deleted}, failed ${result.failed}, '
                    '${result.locked} Locked',
          key: const Key('execute-result-summary'),
        ),
        if (failures.isNotEmpty) ...[
          const SizedBox(height: 8),
          Text('Failures', style: Theme.of(context).textTheme.titleSmall),
          for (final entry in failures)
            Text('${entry.filename}: ${entry.failureReason}'),
        ],
        const SizedBox(height: 8),
        _ReportLocation(path: result.reportFile.path),
      ],
    );
  }
}

class _RemoveFromAlbumResultSection extends StatelessWidget {
  const _RemoveFromAlbumResultSection({required this.result});

  final RemoveFromAlbumResult result;

  @override
  Widget build(BuildContext context) {
    final failures = result.report.entries
        .where((e) => e.outcome == ExecuteOutcome.failed)
        .toList();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      key: const Key('execute-remove-from-album-result-section'),
      children: [
        Text(
          'Removed from Album: ${result.removed}, failed ${result.failed}',
          key: const Key('execute-remove-from-album-result-summary'),
        ),
        if (failures.isNotEmpty) ...[
          const SizedBox(height: 8),
          Text('Failures', style: Theme.of(context).textTheme.titleSmall),
          for (final entry in failures)
            Text('${entry.filename}: ${entry.failureReason}'),
        ],
        const SizedBox(height: 8),
        _ReportLocation(path: result.reportFile.path),
      ],
    );
  }
}

class _ReportLocation extends StatelessWidget {
  const _ReportLocation({required this.path});

  final String path;

  @override
  Widget build(BuildContext context) => Row(
    children: [
      Expanded(
        child: SelectableText(path, key: const Key('execute-report-path')),
      ),
      const SizedBox(width: 8),
      OutlinedButton(
        key: const Key('execute-reveal-report-button'),
        onPressed: () => revealInFileManager(path),
        child: const Text('Reveal in file manager'),
      ),
    ],
  );
}
