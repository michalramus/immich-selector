import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../sources/album.dart';
import 'image_providers.dart';
import 'review_session_controller.dart';
import 'review_set.dart';

/// One culling pass over an Album's Review Set: viewer, filmstrip, `→`/`←`.
///
/// No Keep marking, Dwell, counts, undo or zoom here — that's #4. No grid,
/// no video playback controls — #5/#6. A video entry just shows its preview
/// image like anything else.
class ReviewScreen extends ConsumerWidget {
  const ReviewScreen({required this.album, super.key});

  final Album album;

  /// How many entries on each side of the current position the filmstrip
  /// shows — see [ReviewSessionState.filmstripWindow].
  static const _filmstripRadius = 15;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final session = ref.watch(reviewSessionProvider(album));

    return Scaffold(
      appBar: AppBar(title: Text(album.name)),
      body: switch (session) {
        AsyncError(:final error) => Center(child: Text('$error')),
        AsyncData(:final value) => value.reviewSet.isEmpty
            ? const Center(child: Text('Nothing to review in this Album.'))
            : _ReviewBody(album: album, state: value),
        _ => const Center(child: CircularProgressIndicator()),
      },
    );
  }
}

class _ReviewBody extends ConsumerWidget {
  const _ReviewBody({required this.album, required this.state});

  final Album album;
  final ReviewSessionState state;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final entry = state.current;
    final owner = state.ownerOf(entry.ownerId);

    // CallbackShortcuts needs focus on this subtree to see key events; the
    // review screen is the only thing on it worth typing into, so claiming
    // focus on build is safe rather than fighting for it later.
    return CallbackShortcuts(
      bindings: {
        LogicalKeySet(LogicalKeyboardKey.arrowRight): () =>
            ref.read(reviewSessionProvider(album).notifier).next(),
        LogicalKeySet(LogicalKeyboardKey.arrowLeft): () =>
            ref.read(reviewSessionProvider(album).notifier).previous(),
      },
      child: Focus(
        autofocus: true,
        child: Column(
          children: [
            Expanded(child: _Viewer(album: album, entry: entry)),
            _Metadata(entry: entry, owner: owner),
            SizedBox(
              height: 96,
              child: _Filmstrip(album: album, state: state),
            ),
          ],
        ),
      ),
    );
  }
}

class _Viewer extends ConsumerWidget {
  const _Viewer({required this.album, required this.entry});

  final Album album;
  final ReviewEntry entry;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final preview = ref.watch(
      previewProvider(album.viewingAccountId, entry.assetId),
    );

    return ColoredBox(
      color: Colors.black,
      child: Center(
        child: switch (preview) {
          AsyncData(:final value) => Image.memory(
            Uint8List.fromList(value),
            fit: BoxFit.contain,
          ),
          AsyncError() => const Icon(
            Icons.broken_image_outlined,
            color: Colors.white54,
            size: 48,
          ),
          _ => const CircularProgressIndicator(),
        },
      ),
    );
  }
}

class _Metadata extends StatelessWidget {
  const _Metadata({required this.entry, required this.owner});

  final ReviewEntry entry;

  /// Null should never happen for an Asset drawn from this Session's own
  /// Album — falling back to the raw id keeps that an inert edge case rather
  /// than a crash if it ever did.
  final AlbumOwner? owner;

  @override
  Widget build(BuildContext context) {
    final ownerLabel = switch (owner) {
      null => entry.ownerId,
      AlbumOwner(hasAccount: true, :final displayName) => displayName,
      AlbumOwner(:final displayName) => '$displayName (no Account)',
    };

    final pieces = [
      entry.filename,
      _formatDate(entry.capturedAt),
      ownerLabel,
      ?entry.cameraLabel,
    ];

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      child: Wrap(spacing: 16, children: pieces.map(Text.new).toList()),
    );
  }

  String _formatDate(DateTime date) =>
      '${date.year}-${date.month.toString().padLeft(2, '0')}-'
      '${date.day.toString().padLeft(2, '0')}';
}

class _Filmstrip extends ConsumerWidget {
  const _Filmstrip({required this.album, required this.state});

  final Album album;
  final ReviewSessionState state;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final window = state.filmstripWindow(ReviewScreen._filmstripRadius);
    final currentId = state.current.assetId;

    return ListView.builder(
      scrollDirection: Axis.horizontal,
      // Bounded to the window, not the whole Review Set, so a Set of tens of
      // thousands of Assets never builds more than a few dozen tiles.
      itemCount: window.length,
      itemBuilder: (context, index) {
        final entry = window[index];
        final thumbnail = ref.watch(
          thumbnailProvider(album.viewingAccountId, entry.assetId),
        );
        final isCurrent = entry.assetId == currentId;

        return Container(
          width: 96,
          margin: const EdgeInsets.all(4),
          decoration: BoxDecoration(
            border: Border.all(
              color: isCurrent
                  ? Theme.of(context).colorScheme.primary
                  : Colors.transparent,
              width: 3,
            ),
          ),
          child: Stack(
            fit: StackFit.expand,
            children: [
              switch (thumbnail) {
                AsyncData(:final value) => Image.memory(
                  Uint8List.fromList(value),
                  fit: BoxFit.cover,
                ),
                _ => const ColoredBox(color: Colors.black12),
              },
              if (entry.isStacked)
                const Positioned(
                  right: 4,
                  bottom: 4,
                  child: Icon(
                    Icons.collections_outlined,
                    size: 16,
                    key: Key('stacked-badge'),
                  ),
                ),
            ],
          ),
        );
      },
    );
  }
}
