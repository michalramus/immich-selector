import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/date_format.dart';
import 'review_screen.dart';
import 'sessions_providers.dart';
import 'sessions_service.dart';

/// Every open Review Session, listed on launch with its progress (#9), so a
/// culling pass that spans several evenings is resumed rather than started
/// again.
class SessionsScreen extends ConsumerWidget {
  const SessionsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final sessions = ref.watch(openSessionsProvider);

    return Scaffold(
      appBar: AppBar(title: const Text('Sessions')),
      body: switch (sessions) {
        AsyncError(:final error) => Center(child: Text('$error')),
        AsyncData(:final value) =>
          value.isEmpty
              ? const Center(
                  child: Text(
                    'No open Review Sessions. Start one from Albums or '
                    'Timeline Query.',
                    key: Key('no-open-sessions'),
                  ),
                )
              : RefreshIndicator(
                  onRefresh: () => ref.refresh(openSessionsProvider.future),
                  child: ListView.builder(
                    itemCount: value.length,
                    itemBuilder: (context, index) =>
                        _SessionCard(summary: value[index]),
                  ),
                ),
        _ => const Center(child: CircularProgressIndicator()),
      },
    );
  }
}

class _SessionCard extends ConsumerWidget {
  const _SessionCard({required this.summary});

  final SessionSummary summary;

  Future<void> _resume(BuildContext context, WidgetRef ref) async {
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => ReviewScreen(source: summary.source),
      ),
    );
    ref.invalidate(openSessionsProvider);
  }

  Future<void> _confirmAndAbandon(BuildContext context, WidgetRef ref) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        key: const Key('abandon-session-confirm-dialog'),
        title: const Text('Abandon this Session?'),
        content: Text(
          'This deletes every mark made in "${summary.source.title}" that '
          'no other open Session still needs. This cannot be undone.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            key: const Key('abandon-session-confirm-button'),
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('Abandon'),
          ),
        ],
      ),
    );
    if (confirmed ?? false) {
      await ref.read(sessionsServiceProvider).abandon(summary.source);
      ref.invalidate(openSessionsProvider);
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final counts = summary.counts;
    final total = counts.kept + counts.discarded + counts.unreviewed;

    return Card(
      key: Key('session-card-${summary.source.executionKey}'),
      margin: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      child: ListTile(
        title: Text(summary.source.title),
        subtitle: Text(
          'Keep ${counts.kept} · Discard ${counts.discarded} · '
          'Unreviewed ${counts.unreviewed} (of $total) · '
          'Last opened ${formatDate(summary.lastOpenedAt)}',
        ),
        onTap: () => _resume(context, ref),
        trailing: IconButton(
          key: const Key('abandon-session-button'),
          icon: const Icon(Icons.delete_outline),
          tooltip: 'Abandon',
          onPressed: () => _confirmAndAbandon(context, ref),
        ),
      ),
    );
  }
}
