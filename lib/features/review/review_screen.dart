import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/date_format.dart';
import '../sources/album.dart';
import 'grid_geometry.dart';
import 'image_providers.dart';
import 'marks_providers.dart';
import 'marks_service.dart';
import 'review_session_controller.dart';
import 'review_set.dart';

/// The transform that scales a child by [scale] about the centre of
/// [viewport], rather than about the matrix origin (its top-left corner).
///
/// Scaling from the origin is what used to push a zoomed-in image toward the
/// bottom-right instead of toward the middle: `InteractiveViewer`'s child is
/// already centred in its viewport at `scale == 1`, so growing every point's
/// distance from `(0, 0)` moves that centre away from the viewport's own
/// centre instead of leaving it in place. [viewport] is null before the
/// first layout pass has measured anything, in which case this falls back to
/// a plain scale — harmless, since nothing has zoomed away from `1.0` yet.
Matrix4 centeredZoomMatrix(double scale, Size? viewport) {
  final matrix = Matrix4.identity();
  if (viewport == null || viewport.width <= 0 || viewport.height <= 0) {
    return matrix..scaleByDouble(scale, scale, scale, 1);
  }
  final cx = viewport.width / 2;
  final cy = viewport.height / 2;
  return matrix
    ..translateByDouble(cx, cy, 0, 1)
    ..scaleByDouble(scale, scale, scale, 1)
    ..translateByDouble(-cx, -cy, 0, 1);
}

/// Whether the Reviewer is looking at one Asset at a time, or the whole
/// Review Set at grid scale (#5). `G` toggles between the two; both read and
/// drive the same shared [ReviewSessionState].
enum ReviewViewMode { viewer, grid }

/// Right-click actions on the current selection — the mouse-driven equivalent
/// of `space`/`R`/`shift+R`/`cmd+Z`, for whoever would rather click than
/// learn the keymap. Each menu item names its keyboard shortcut too, so the
/// menu doubles as a discovery path toward it.
enum _SelectionMenuAction { toggleKeep, markReviewed, markUnreviewed, undo }

/// Shows the right-click menu for the current selection at [position] (in
/// global coordinates, as `GestureDetector`'s secondary-tap callbacks report
/// it) and runs whichever action was chosen against [notifier] — shared by
/// the viewer and the grid rather than built twice.
Future<void> showSelectionContextMenu(
  BuildContext context,
  Offset position,
  ReviewSession notifier,
) async {
  final action = await showMenu<_SelectionMenuAction>(
    context: context,
    position: RelativeRect.fromLTRB(
      position.dx,
      position.dy,
      position.dx,
      position.dy,
    ),
    // A culling tool is used all day; a fade/scale on every right-click adds
    // up to real friction for no benefit over the menu just appearing.
    popUpAnimationStyle: AnimationStyle.noAnimation,
    items: const [
      PopupMenuItem(
        value: _SelectionMenuAction.toggleKeep,
        child: Text('Toggle Keep (Space)'),
      ),
      PopupMenuItem(
        value: _SelectionMenuAction.markReviewed,
        child: Text('Mark Reviewed (R)'),
      ),
      PopupMenuItem(
        value: _SelectionMenuAction.markUnreviewed,
        child: Text('Mark Unreviewed (Shift+R)'),
      ),
      PopupMenuDivider(),
      PopupMenuItem(
        value: _SelectionMenuAction.undo,
        child: Text('Undo (Cmd+Z)'),
      ),
    ],
  );
  switch (action) {
    case _SelectionMenuAction.toggleKeep:
      await notifier.toggleKeepOnSelection();
    case _SelectionMenuAction.markReviewed:
      await notifier.markSelectionReviewed();
    case _SelectionMenuAction.markUnreviewed:
      await notifier.markSelectionUnreviewed();
    case _SelectionMenuAction.undo:
      await notifier.undoLastMark();
    case null:
      break;
  }
}

/// One culling pass over an Album's Review Set: viewer or grid, filmstrip,
/// `→`/`←`, Keep marking with Dwell-earned Reviewed, live counts, undo,
/// zoom, and — shared across both views — a selection with bulk actions.
///
/// No video playback controls — #6. A video entry just shows its preview
/// image like anything else.
class ReviewScreen extends ConsumerWidget {
  const ReviewScreen({required this.album, super.key});

  final Album album;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final session = ref.watch(reviewSessionProvider(album));

    return Scaffold(
      appBar: AppBar(title: Text(album.name)),
      body: switch (session) {
        AsyncError(:final error) => Center(child: Text('$error')),
        AsyncData(:final value) =>
          value.reviewSet.isEmpty
              ? const Center(child: Text('Nothing to review in this Album.'))
              : _ReviewShell(album: album, state: value),
        _ => const Center(child: CircularProgressIndicator()),
      },
    );
  }
}

/// Owns which view is on screen (#5's `G` toggle) and every shortcut shared
/// by both: movement, selection and bulk marking. Hosting these one level
/// above [_ReviewBody]/[_ReviewGrid] — rather than in each separately — is
/// what makes "switching never loses your place" trivially true: neither
/// view is ever unmounted along with the state the other needs.
class _ReviewShell extends ConsumerStatefulWidget {
  const _ReviewShell({required this.album, required this.state});

  final Album album;
  final ReviewSessionState state;

  @override
  ConsumerState<_ReviewShell> createState() => _ReviewShellState();
}

class _ReviewShellState extends ConsumerState<_ReviewShell> {
  ReviewViewMode _mode = ReviewViewMode.viewer;

  void _toggleMode() => setState(() {
    _mode = _mode == ReviewViewMode.viewer
        ? ReviewViewMode.grid
        : ReviewViewMode.viewer;
  });

  @override
  Widget build(BuildContext context) {
    final album = widget.album;
    final state = widget.state;
    final marks = ref.watch(marksProvider).value ?? const {};
    final counts = computeReviewCounts(state.reviewSet, marks);
    final notifier = ref.read(reviewSessionProvider(album).notifier);

    // The sole Focus/autofocus for this screen — both _ReviewBody's own
    // (zoom-only) CallbackShortcuts and this one share it, since Flutter
    // walks every Shortcuts ancestor of the focused node, innermost first.
    return CallbackShortcuts(
      bindings: {
        LogicalKeySet(LogicalKeyboardKey.arrowRight): notifier.next,
        LogicalKeySet(LogicalKeyboardKey.arrowLeft): notifier.previous,
        LogicalKeySet(LogicalKeyboardKey.shift, LogicalKeyboardKey.arrowRight):
            notifier.extendSelectionNext,
        LogicalKeySet(LogicalKeyboardKey.shift, LogicalKeyboardKey.arrowLeft):
            notifier.extendSelectionPrevious,
        LogicalKeySet(LogicalKeyboardKey.space): notifier.toggleKeepOnSelection,
        LogicalKeySet(LogicalKeyboardKey.keyR): notifier.markSelectionReviewed,
        LogicalKeySet(LogicalKeyboardKey.shift, LogicalKeyboardKey.keyR):
            notifier.markSelectionUnreviewed,
        LogicalKeySet(LogicalKeyboardKey.keyN): notifier.jumpToNextUnreviewed,
        LogicalKeySet(LogicalKeyboardKey.meta, LogicalKeyboardKey.keyZ):
            notifier.undoLastMark,
        LogicalKeySet(LogicalKeyboardKey.meta, LogicalKeyboardKey.keyA):
            notifier.selectAll,
        LogicalKeySet(LogicalKeyboardKey.keyG): _toggleMode,
      },
      // No Focus here: CallbackShortcuts dispatches by walking UP from
      // whichever node actually holds focus, so the autofocus Focus must sit
      // *below* this (and below _ReviewBody's own zoom CallbackShortcuts)
      // for both to be real ancestors of it — see _ReviewBody/_ReviewGrid,
      // each of which owns its own autofocus Focus for exactly that reason.
      child: Column(
        children: [
          Expanded(
            child: switch (_mode) {
              ReviewViewMode.viewer => _ReviewBody(album: album, state: state),
              ReviewViewMode.grid => _ReviewGrid(album: album, state: state),
            },
          ),
          Row(
            children: [
              _CountsBar(counts: counts),
              _SelectionBar(count: state.selectedIndices.length),
            ],
          ),
        ],
      ),
    );
  }
}

/// "`N` selected" — always visible (#5), in both the viewer and the grid, so
/// the scale of a bulk action is clear before it's taken.
class _SelectionBar extends StatelessWidget {
  const _SelectionBar({required this.count});

  final int count;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
    child: Text('$count selected', key: const Key('selection-count')),
  );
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

  /// The viewer's own viewport size, as of the last build — [_recenter]
  /// needs it to scale about the centre rather than the top-left corner, but
  /// can run from `didUpdateWidget` (mid-build), when reading a RenderBox's
  /// size is forbidden; a size cached from [LayoutBuilder] one build behind
  /// is a non-issue since the viewport practically never resizes between one
  /// Asset and the next.
  Size? _viewportSize;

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

  void _recenter() =>
      _transform.value = centeredZoomMatrix(_zoomScale, _viewportSize);

  @override
  Widget build(BuildContext context) {
    final album = widget.album;
    final state = widget.state;
    final entry = state.current;
    final owner = state.ownerOf(entry.ownerId);
    final marks = ref.watch(marksProvider).value ?? const {};
    final notifier = ref.read(reviewSessionProvider(album).notifier);

    // Zoom is the only binding still local to the viewer — movement,
    // selection and bulk marking are shared with the grid and live on
    // _ReviewShell. CallbackShortcuts dispatches by walking UP from the
    // focused node's ancestors, so the autofocus Focus has to be the
    // innermost thing here: _ReviewShell's shared CallbackShortcuts and this
    // one both need to be true ancestors of it, not the other way round.
    return CallbackShortcuts(
      bindings: {
        LogicalKeySet(LogicalKeyboardKey.equal): _zoomIn,
        LogicalKeySet(LogicalKeyboardKey.minus): _zoomOut,
        LogicalKeySet(LogicalKeyboardKey.digit0): _zoomFit,
        LogicalKeySet(LogicalKeyboardKey.digit1): _zoomActual,
      },
      child: Focus(
        autofocus: true,
        child: Column(
          children: [
            Expanded(
              child: LayoutBuilder(
                builder: (context, constraints) {
                  _viewportSize = constraints.biggest;
                  return GestureDetector(
                    onSecondaryTapUp: (details) => showSelectionContextMenu(
                      context,
                      details.globalPosition,
                      notifier,
                    ),
                    child: _buildViewer(album, entry, marks[entry.assetId]),
                  );
                },
              ),
            ),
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
    final previewAsync = ref.watch(
      previewProvider(album.viewingAccountId, entry.assetId),
    );
    if (previewAsync case AsyncError()) {
      return const ColoredBox(
        color: Colors.black,
        child: Center(
          child: Icon(
            Icons.broken_image_outlined,
            color: Colors.white54,
            size: 48,
          ),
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
  const _Filmstrip({
    required this.album,
    required this.state,
    required this.marks,
  });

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
    final viewport = _controller.position.viewportDimension;
    final target =
        (widget.state.currentIndex * _tileExtent) - (viewport - _tileExtent) / 2;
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
    final reviewSet = widget.state.reviewSet;
    final currentId = widget.state.current.assetId;
    final album = widget.album;
    final notifier = ref.read(reviewSessionProvider(album).notifier);

    return ListView.builder(
      controller: _controller,
      scrollDirection: Axis.horizontal,
      itemExtent: _tileExtent,
      // A fixed itemExtent lets ListView.builder compute exactly which
      // indices are visible for any scroll offset, so it only ever builds
      // (and only ever watches a thumbnailProvider for) what's actually on
      // screen — a Review Set of tens of thousands of Assets is just as
      // cheap to scroll through as one of ten. Bounding this to a window
      // around currentIndex, as earlier code did, actually made things
      // worse: dragging the scrollbar could run clean off the end of that
      // window with nothing beyond it to scroll to, well short of the
      // Review Set's actual end.
      itemCount: reviewSet.length,
      itemBuilder: (context, absoluteIndex) {
        final entry = reviewSet.entries[absoluteIndex];
        final thumbnail = ref.watch(
          thumbnailProvider(album.viewingAccountId, entry.assetId),
        );
        final isCurrent = entry.assetId == currentId;
        final isSelected = widget.state.selectedIndices.contains(absoluteIndex);
        final mark = widget.marks[entry.assetId] ?? MarkState.unreviewed;

        return GestureDetector(
          // A plain click jumps straight to this Asset, collapsing the
          // selection to just it; cmd+click and shift+click do the same
          // toggle/range-extend the grid's mouse gestures give, so a
          // selection can be built from the filmstrip without switching to
          // the grid first.
          onTap: () {
            if (HardwareKeyboard.instance.isMetaPressed) {
              notifier.toggleIndexSelection(absoluteIndex);
            } else if (HardwareKeyboard.instance.isShiftPressed) {
              notifier.extendSelectionTo(absoluteIndex);
            } else {
              notifier.replaceSelection({
                absoluteIndex,
              }, current: absoluteIndex);
            }
          },
          // Right-click an unselected thumbnail to act on just it, same
          // "right-click selects first" convention as the grid; right-click
          // one already in the selection to act on the whole thing.
          onSecondaryTapUp: (details) {
            if (!widget.state.selectedIndices.contains(absoluteIndex)) {
              notifier.replaceSelection({
                absoluteIndex,
              }, current: absoluteIndex);
            }
            showSelectionContextMenu(context, details.globalPosition, notifier);
          },
          child: Container(
            key: Key('filmstrip-tile-${entry.assetId}'),
            width: 96,
            margin: const EdgeInsets.all(4),
            decoration: BoxDecoration(
              border: Border.all(
                // Current gets a full-strength border; a selected-but-not-
                // current entry gets the same colour at half strength, so a
                // multi-Asset selection reads clearly on its own rather than
                // only via the (easy-to-miss-on-a-bright-thumbnail) tint
                // below.
                color: isCurrent
                    ? Theme.of(context).colorScheme.primary
                    : isSelected
                    ? Theme.of(context).colorScheme.primary.withValues(alpha: 0.6)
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
                // A second, independent channel for the Selection, same as
                // the grid: shift+arrows/cmd+click/a rubber-band drag in the
                // grid can select more than one entry, and that selection
                // must stay visible here too, not just on whichever one is
                // current.
                if (isSelected)
                  ColoredBox(
                    key: const Key('filmstrip-tile-selected'),
                    color: Theme.of(
                      context,
                    ).colorScheme.primary.withValues(alpha: 0.4),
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
          ),
        );
      },
    );
  }
}

/// The whole Review Set at grid scale (#5): a virtualized, scrollable grid
/// where cmd+click, shift+arrow (handled one level up, by `_ReviewShell`)
/// and a rubber-band drag all work the same selection as the viewer.
class _ReviewGrid extends ConsumerStatefulWidget {
  const _ReviewGrid({required this.album, required this.state});

  final Album album;
  final ReviewSessionState state;

  @override
  ConsumerState<_ReviewGrid> createState() => _ReviewGridState();
}

class _ReviewGridState extends ConsumerState<_ReviewGrid> {
  /// Target tile size the column count is derived from — not exact, since
  /// the available width rarely divides evenly, but fixed once computed for
  /// a given layout so rubber-band hit-testing can rely on it exactly.
  static const _targetTileExtent = 160.0;

  /// Below this, a drag is treated as a plain click rather than a
  /// rubber-band (a real mouse-down-up never lands at the exact same pixel).
  static const _clickThreshold = 4.0;

  final _controller = ScrollController();
  int _columnCount = 1;

  /// The drag rectangle, in grid-content coordinates (i.e. already adjusted
  /// for scroll offset) — null outside of an active rubber-band drag.
  Rect? _dragRect;
  Offset? _dragStart;

  /// The drag's latest position, in grid-content coordinates — `DragEndDetails`
  /// carries no position of its own, so this is what [_onPanEnd] uses to find
  /// the tile actually under the release point, rather than `_dragRect`'s
  /// bounding-box corner (which stays fixed at the drag's start corner when
  /// dragging "backwards", e.g. bottom-right up to top-left).
  Offset? _dragEnd;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback(
      (_) => _scrollToCurrent(animate: false),
    );
  }

  @override
  void didUpdateWidget(_ReviewGrid oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.state.currentIndex != widget.state.currentIndex) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _scrollToCurrent());
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  int get _lastIndex => widget.state.reviewSet.length - 1;

  int get _maxRow => _lastIndex ~/ _columnCount;

  /// Centres the current entry's row in the viewport — the grid's analogue
  /// of `_FilmstripState._scrollToCurrent`.
  void _scrollToCurrent({bool animate = true}) {
    if (!_controller.hasClients) return;
    final row = widget.state.currentIndex ~/ _columnCount;
    final viewport = _controller.position.viewportDimension;
    final target =
        (row * _targetTileExtent) - (viewport - _targetTileExtent) / 2;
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

  /// A viewport-local position (as `GestureDetector` reports it) translated
  /// into grid-content coordinates, by folding in how far scrolled down.
  Offset _toContent(Offset local) =>
      Offset(local.dx, local.dy + _controller.offset);

  int _indexAtContent(Offset point) {
    final col = (point.dx / _targetTileExtent).floor().clamp(
      0,
      _columnCount - 1,
    );
    final row = (point.dy / _targetTileExtent).floor().clamp(0, _maxRow);
    return (row * _columnCount + col).clamp(0, _lastIndex);
  }

  void _onPanDown(DragDownDetails details) {
    final point = _toContent(details.localPosition);
    final notifier = ref.read(reviewSessionProvider(widget.album).notifier);
    if (HardwareKeyboard.instance.isMetaPressed) {
      _dragStart = null;
      notifier.toggleIndexSelection(_indexAtContent(point));
      return;
    }
    if (HardwareKeyboard.instance.isShiftPressed) {
      _dragStart = null;
      notifier.extendSelectionTo(_indexAtContent(point));
      return;
    }
    _dragStart = point;
    setState(() => _dragRect = Rect.fromPoints(point, point));
  }

  void _onPanUpdate(DragUpdateDetails details) {
    final start = _dragStart;
    if (start == null) return;
    final end = _toContent(details.localPosition);
    setState(() => _dragRect = Rect.fromPoints(start, end));
    _dragEnd = end;
  }

  void _onPanEnd(DragEndDetails details) {
    final rect = _dragRect;
    final start = _dragStart;
    final end = _dragEnd;
    _dragRect = null;
    _dragStart = null;
    _dragEnd = null;
    setState(() {});
    if (rect == null || start == null) return;

    final notifier = ref.read(reviewSessionProvider(widget.album).notifier);
    if (rect.width < _clickThreshold && rect.height < _clickThreshold) {
      final index = _indexAtContent(start);
      notifier.replaceSelection({index}, current: index);
      return;
    }

    final current = _indexAtContent(end ?? Offset(rect.right, rect.bottom));
    final indices = indicesInRect(
      rect,
      columnCount: _columnCount,
      tileExtent: _targetTileExtent,
      itemCount: widget.state.reviewSet.length,
    );
    notifier.replaceSelection(
      indices.isEmpty ? {current} : indices,
      current: current,
    );
  }

  /// Right-click a tile already in the selection to act on the whole thing;
  /// right-click an unselected one to act on just that tile, same as the
  /// usual "right-click selects first" convention.
  void _onSecondaryTapUp(TapUpDetails details) {
    final notifier = ref.read(reviewSessionProvider(widget.album).notifier);
    final index = _indexAtContent(_toContent(details.localPosition));
    if (!widget.state.selectedIndices.contains(index)) {
      notifier.replaceSelection({index}, current: index);
    }
    showSelectionContextMenu(context, details.globalPosition, notifier);
  }

  @override
  Widget build(BuildContext context) {
    final album = widget.album;
    final state = widget.state;
    final marks = ref.watch(marksProvider).value ?? const {};

    return LayoutBuilder(
      builder: (context, constraints) {
        _columnCount = (constraints.maxWidth / _targetTileExtent).floor().clamp(
          1,
          1 << 20,
        );

        return GestureDetector(
          onPanDown: _onPanDown,
          onPanUpdate: _onPanUpdate,
          onPanEnd: _onPanEnd,
          onSecondaryTapUp: _onSecondaryTapUp,
          // Needed so _ReviewShell's shared CallbackShortcuts (arrows,
          // shift+arrows, space, R, cmd+A, cmd+Z, G) has a real descendant
          // focus node to dispatch key events from while the grid is
          // mounted — see the longer note on this in _ReviewBody.
          child: Focus(
            autofocus: true,
            child: Stack(
              children: [
                GridView.builder(
                  controller: _controller,
                  padding: EdgeInsets.zero,
                  gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                    crossAxisCount: _columnCount,
                  ),
                  // Lazily built, same as the filmstrip — this is what keeps
                  // a Review Set of tens of thousands of Assets scrolling
                  // smoothly rather than building every tile up front.
                  itemCount: state.reviewSet.length,
                  itemBuilder: (context, index) =>
                      _tile(context, album, state, index, marks),
                ),
                if (_dragRect case final rect?)
                  Positioned(
                    left: rect.left,
                    top: rect.top - _controller.offset,
                    width: rect.width,
                    height: rect.height,
                    child: IgnorePointer(
                      child: Container(
                        key: const Key('rubber-band'),
                        decoration: BoxDecoration(
                          color: Theme.of(context).colorScheme.primary
                              .withValues(alpha: 0.15),
                          border: Border.all(
                            color: Theme.of(context).colorScheme.primary,
                          ),
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _tile(
    BuildContext context,
    Album album,
    ReviewSessionState state,
    int index,
    Map<String, MarkState> marks,
  ) {
    final entry = state.reviewSet.entries[index];
    final mark = marks[entry.assetId] ?? MarkState.unreviewed;
    final isCurrent = index == state.currentIndex;
    final isSelected = state.selectedIndices.contains(index);
    final thumbnail = ref.watch(
      thumbnailProvider(album.viewingAccountId, entry.assetId),
    );

    return Container(
      margin: const EdgeInsets.all(2),
      decoration: BoxDecoration(
        border: Border.all(
          // Current gets a full-strength border; a selected-but-not-current
          // tile gets the same colour at half strength, so a multi-Asset
          // selection reads clearly on its own rather than only via the
          // (easy-to-miss-on-a-bright-thumbnail) tint below.
          color: isCurrent
              ? Theme.of(context).colorScheme.primary
              : isSelected
              ? Theme.of(context).colorScheme.primary.withValues(alpha: 0.6)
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
          if (mark.reviewed)
            ColoredBox(
              color: mark.kept
                  ? Colors.green.withValues(alpha: 0.35)
                  : Colors.black.withValues(alpha: 0.45),
            ),
          if (isSelected)
            ColoredBox(
              key: const Key('grid-tile-selected'),
              color: Theme.of(context).colorScheme.primary
                  .withValues(alpha: 0.4),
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
  }
}
