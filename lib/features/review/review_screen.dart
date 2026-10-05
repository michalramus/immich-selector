import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/date_format.dart';
import '../sources/album.dart';
import 'image_providers.dart';
import 'marks_providers.dart';
import 'marks_service.dart';
import 'review_session_controller.dart';
import 'review_set.dart';

/// One culling pass over an Album's Review Set: viewer, filmstrip, `→`/`←`,
/// Keep marking with Dwell-earned Reviewed, live counts, undo and zoom.
///
/// No grid, no video playback controls — #5/#6. A video entry just shows its
/// preview image like anything else.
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

class _ReviewBody extends ConsumerStatefulWidget {
  const _ReviewBody({required this.album, required this.state});

  final Album album;
  final ReviewSessionState state;

  @override
  ConsumerState<_ReviewBody> createState() => _ReviewBodyState();
}

class _ReviewBodyState extends ConsumerState<_ReviewBody> {
  /// `1.0` means "fit to window" (`BoxFit.contain`, today's baseline — and
  /// `InteractiveViewer`'s own identity scale, since its child is the
  /// already-fitted image). `=`/`-` multiply/divide it; `0` resets it; `1`
  /// jumps to [_actualSizeScale], a fixed "look closer" level — true 1:1
  /// native-pixel mapping would need decoding each rendition's intrinsic
  /// size, which only ever resolves through a real async codec gap tests
  /// can't drive without `tester.runAsync`, so this trades exact-100% for a
  /// level that's simple, deterministic and still answers "check focus
  /// before keeping a shot". Deliberately not reset when the current Asset
  /// changes — persisting it across moves is the point (#4's "zoom level
  /// persists across Assets").
  double _zoomScale = 1.0;

  static const _actualSizeScale = 3.0;
  static const _zoomStep = 1.25;
  static const _zoomMax = 16.0;

  final _transform = TransformationController();

  /// Full resolution is fetched once zoomed in at all past fit — simpler
  /// than comparing against a decoded native size, and still answers "full
  /// resolution only past 100%" (zoom-in-at-all implies wanting more detail
  /// than the preview rendition offers).
  bool get _wantsOriginal => _zoomScale > 1.0;

  @override
  void didUpdateWidget(_ReviewBody oldWidget) {
    super.didUpdateWidget(oldWidget);
    // The zoom *level* deliberately persists across Assets (see the field
    // doc above), but a pan offset is specific to whatever corner of the
    // old image was being inspected — carrying it over would show the new
    // Asset off-centre instead of newly-current and framed the same way.
    if (oldWidget.state.currentIndex != widget.state.currentIndex) {
      _recenter();
    }
  }

  @override
  void dispose() {
    _transform.dispose();
    super.dispose();
  }

  void _zoomFit() => _setZoom(1.0);

  void _zoomActual() => _setZoom(_actualSizeScale);

  void _zoomIn() => _setZoom((_zoomScale * _zoomStep).clamp(1.0, _zoomMax));

  void _zoomOut() => _setZoom((_zoomScale / _zoomStep).clamp(1.0, _zoomMax));

  void _setZoom(double scale) {
    setState(() => _zoomScale = scale);
    _recenter();
  }

  void _recenter() {
    _transform.value = Matrix4.identity()
      ..scaleByDouble(_zoomScale, _zoomScale, _zoomScale, 1);
  }

  @override
  Widget build(BuildContext context) {
    final album = widget.album;
    final state = widget.state;
    final entry = state.current;
    final owner = state.ownerOf(entry.ownerId);
    final marks = ref.watch(marksProvider).value ?? const {};
    final counts = computeReviewCounts(state.reviewSet, marks);
    final notifier = ref.read(reviewSessionProvider(album).notifier);

    // CallbackShortcuts needs focus on this subtree to see key events; the
    // review screen is the only thing on it worth typing into, so claiming
    // focus on build is safe rather than fighting for it later.
    return CallbackShortcuts(
      bindings: {
        LogicalKeySet(LogicalKeyboardKey.arrowRight): notifier.next,
        LogicalKeySet(LogicalKeyboardKey.arrowLeft): notifier.previous,
        LogicalKeySet(LogicalKeyboardKey.space): notifier.toggleKeep,
        LogicalKeySet(LogicalKeyboardKey.keyN): notifier.jumpToNextUnreviewed,
        LogicalKeySet(LogicalKeyboardKey.meta, LogicalKeyboardKey.keyZ): notifier.undoLastMark,
        LogicalKeySet(LogicalKeyboardKey.equal): _zoomIn,
        LogicalKeySet(LogicalKeyboardKey.minus): _zoomOut,
        LogicalKeySet(LogicalKeyboardKey.digit0): _zoomFit,
        LogicalKeySet(LogicalKeyboardKey.digit1): _zoomActual,
      },
      child: Focus(
        autofocus: true,
        child: Column(
          children: [
            Expanded(child: _buildViewer(album, entry, marks[entry.assetId])),
            _CountsBar(counts: counts),
            _Metadata(entry: entry, owner: owner),
            SizedBox(
              height: 96,
              child: _Filmstrip(album: album, state: state, marks: marks),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildViewer(Album album, ReviewEntry entry, MarkState? mark) {
    final previewAsync = ref.watch(previewProvider(album.viewingAccountId, entry.assetId));
    if (previewAsync case AsyncError()) {
      return const ColoredBox(
        color: Colors.black,
        child: Center(
          child: Icon(Icons.broken_image_outlined, color: Colors.white54, size: 48),
        ),
      );
    }
    final previewBytes = previewAsync.value;
    if (previewBytes == null) {
      return const ColoredBox(
        color: Colors.black,
        child: Center(child: CircularProgressIndicator()),
      );
    }

    final originalAsync = _wantsOriginal
        ? ref.watch(originalProvider(album.viewingAccountId, entry.assetId))
        : null;
    final displayBytes = originalAsync?.value ?? previewBytes;

    return ColoredBox(
      color: Colors.black,
      child: Stack(
        children: [
          InteractiveViewer(
            transformationController: _transform,
            panEnabled: true,
            scaleEnabled: false,
            boundaryMargin: const EdgeInsets.all(double.infinity),
            minScale: 1.0,
            maxScale: _zoomMax,
            child: Center(
              child: Image.memory(_asBytes(displayBytes), fit: BoxFit.contain),
            ),
          ),
          if (mark?.kept ?? false)
            const Positioned(
              right: 16,
              top: 16,
              child: Icon(
                Icons.check_circle,
                color: Colors.greenAccent,
                size: 32,
                key: Key('keep-badge'),
              ),
            ),
        ],
      ),
    );
  }
}

/// Converts the cache's plain `List<int>` to the typed bytes `Image.memory`
/// and `MemoryImage` both want.
///
/// Memoized per source-list identity (weakly, via [Expando]): `MemoryImage`
/// keys on its bytes' own identity, not content (see its `==`), so handing
/// it a freshly-allocated `Uint8List` on every rebuild — even one with
/// identical content — makes every rebuild look like a brand new image
/// worth decoding again. A provider's cached bytes keep the same identity
/// across rebuilds, so converting once and reusing that lets `ImageCache`
/// actually recognise "already decoded this" instead of queuing an unbounded
/// pile-up of real decodes that outlives the test pumping it.
final _bytesCache = Expando<Uint8List>();

Uint8List _asBytes(List<int> bytes) {
  if (bytes is Uint8List) return bytes;
  return _bytesCache[bytes] ??= Uint8List.fromList(bytes);
}

class _CountsBar extends StatelessWidget {
  const _CountsBar({required this.counts});

  final ReviewCounts counts;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
    child: Text(
      'Keep ${counts.kept} · Discard ${counts.discarded} · Unreviewed ${counts.unreviewed}',
      key: const Key('review-counts'),
    ),
  );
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
  const _Filmstrip({required this.album, required this.state, required this.marks});

  final Album album;
  final ReviewSessionState state;
  final Map<String, MarkState> marks;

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
        final mark = widget.marks[entry.assetId] ?? MarkState.unreviewed;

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
                  _asBytes(value),
                  fit: BoxFit.cover,
                ),
                _ => const ColoredBox(color: Colors.black12),
              },
              // A translucent overlay — a channel independent of the
              // current-entry border above — shows Review State at a glance.
              if (mark.reviewed)
                ColoredBox(
                  color: mark.kept
                      ? Colors.green.withValues(alpha: 0.35)
                      : Colors.black.withValues(alpha: 0.45),
                ),
              if (mark.kept)
                const Positioned(
                  left: 4,
                  bottom: 4,
                  child: Icon(
                    Icons.check_circle,
                    size: 16,
                    color: Colors.greenAccent,
                    key: Key('kept-badge'),
                  ),
                )
              else if (mark.isDiscard)
                const Positioned(
                  left: 4,
                  bottom: 4,
                  child: Icon(
                    Icons.remove_circle,
                    size: 16,
                    color: Colors.white70,
                    key: Key('discard-badge'),
                  ),
                ),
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
