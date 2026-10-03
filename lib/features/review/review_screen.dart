import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/date_format.dart';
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
      formatDate(entry.capturedAt),
      ownerLabel,
      ?entry.cameraLabel,
    ];

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      child: Wrap(spacing: 16, children: pieces.map(Text.new).toList()),
    );
  }
}

class _Filmstrip extends ConsumerStatefulWidget {
  const _Filmstrip({required this.album, required this.state});

  final Album album;
  final ReviewSessionState state;

  @override
  ConsumerState<_Filmstrip> createState() => _FilmstripState();
}

class _FilmstripState extends ConsumerState<_Filmstrip> {
  // Matches each tile's `width: 96` plus its `margin: EdgeInsets.all(4)` on
  // both sides, so scroll-offset math below can work in whole tiles.
  static const _tileExtent = 104.0;

  final _controller = ScrollController();

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback(
      (_) => _scrollToCurrent(animate: false),
    );
  }

  @override
  void didUpdateWidget(_Filmstrip oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.state.currentIndex != widget.state.currentIndex) {
      _scrollToCurrent();
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  /// Centres the current entry in the viewport.
  ///
  /// Without this, a held arrow key moves `currentIndex` well past whatever
  /// the filmstrip happened to be scrolled to on first build, leaving the
  /// Asset the Reviewer is actually looking at off-screen.
  void _scrollToCurrent({bool animate = true}) {
    if (!_controller.hasClients) return;
    final window = widget.state.filmstripWindow(ReviewScreen._filmstripRadius);
    final currentId = widget.state.current.assetId;
    final localIndex = window.indexWhere((e) => e.assetId == currentId);
    if (localIndex < 0) return;

    final viewport = _controller.position.viewportDimension;
    final target = (localIndex * _tileExtent) - (viewport - _tileExtent) / 2;
    final clamped = target.clamp(0.0, _controller.position.maxScrollExtent);

    if (animate) {
      _controller.animateTo(
        clamped,
        duration: const Duration(milliseconds: 200),
        curve: Curves.easeOut,
      );
    } else {
      _controller.jumpTo(clamped);
    }
  }

  @override
  Widget build(BuildContext context) {
    final window = widget.state.filmstripWindow(ReviewScreen._filmstripRadius);
    final currentId = widget.state.current.assetId;
    final album = widget.album;

    return ListView.builder(
      controller: _controller,
      scrollDirection: Axis.horizontal,
      itemExtent: _tileExtent,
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
