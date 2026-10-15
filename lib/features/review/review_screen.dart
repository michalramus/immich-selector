import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/date_format.dart';
import '../../core/immich/album.dart';
import '../../core/immich/asset_detail.dart';
import '../../core/immich/immich_asset.dart';
import '../execute/execute_screen.dart';
import '../sources/album.dart';
import '../sources/source.dart';
import 'asset_detail_providers.dart';
import 'grid_geometry.dart';
import 'image_providers.dart';
import 'marks_providers.dart';
import 'marks_service.dart';
import 'review_session_controller.dart';
import 'review_set.dart';
import 'sessions_service.dart';
import 'video_playback.dart';
import 'video_providers.dart';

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

/// Applies a [SelectionGesture] to [index] — the one place the grid's mouse
/// gestures and the filmstrip's tap agree on what toggle/extend/replace mean.
void _applySelectionGesture(
  SelectionGesture gesture,
  ReviewSession notifier,
  int index,
) {
  switch (gesture) {
    case SelectionGesture.toggle:
      notifier.toggleIndexSelection(index);
    case SelectionGesture.extend:
      notifier.extendSelectionTo(index);
    case SelectionGesture.replace:
      notifier.replaceSelection({index}, current: index);
  }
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

/// One culling pass over a Source's Review Set: viewer or grid, filmstrip,
/// `→`/`←`, Keep marking with Dwell-earned Reviewed, live counts, undo,
/// zoom, and — shared across both views — a selection with bulk actions.
///
/// A video entry autoplays muted and looping in the viewer, with `K`
/// pause/resume, `J`/`L` scrub and a draggable scrub bar (#6) — `space`
/// still means Keep, never play/pause, exactly as it does for a photo.
class ReviewScreen extends ConsumerStatefulWidget {
  const ReviewScreen({required this.source, super.key});

  final Source source;

  @override
  ConsumerState<ReviewScreen> createState() => _ReviewScreenState();
}

class _ReviewScreenState extends ConsumerState<ReviewScreen> {
  /// Whether the fuller Asset info panel (#10) is docked on the right -
  /// closed by default so it never shrinks the viewer uninvited. Owned here,
  /// above the AsyncValue switch below, so the AppBar's toggle button and
  /// `_ReviewShell`'s `I` shortcut always drive the same state regardless of
  /// which Review Set/Session is currently shown.
  bool _showInfoPanel = false;

  /// Which view is on screen (#5's `G` toggle). Owned here, above the
  /// AsyncValue switch below, for the same reason as [_showInfoPanel]: the
  /// AppBar's toggle button and `_ReviewShell`'s `G` shortcut must drive the
  /// same state regardless of which Review Set/Session is currently shown.
  ReviewViewMode _mode = ReviewViewMode.viewer;

  void _toggleInfoPanel() => setState(() => _showInfoPanel = !_showInfoPanel);

  void _toggleMode() => setState(() {
    _mode = _mode == ReviewViewMode.viewer
        ? ReviewViewMode.grid
        : ReviewViewMode.viewer;
  });

  @override
  Widget build(BuildContext context) {
    final source = widget.source;
    final session = ref.watch(reviewSessionProvider(source));

    return Scaffold(
      appBar: AppBar(
        title: Text(source.title),
        actions: [
          IconButton(
            key: const Key('toggle-view-mode-button'),
            icon: Icon(
              _mode == ReviewViewMode.grid
                  ? Icons.grid_view
                  : Icons.grid_view_outlined,
            ),
            tooltip: 'Toggle grid view (G)',
            onPressed: _toggleMode,
          ),
          IconButton(
            key: const Key('toggle-info-panel-button'),
            icon: Icon(_showInfoPanel ? Icons.info : Icons.info_outline),
            tooltip: 'Toggle Asset info panel (I)',
            onPressed: _toggleInfoPanel,
          ),
          IconButton(
            key: const Key('open-execute-button'),
            icon: const Icon(Icons.fact_check_outlined),
            tooltip: 'Execute (⌘↵)',
            onPressed: () => Navigator.of(context).push(
              MaterialPageRoute<void>(
                builder: (_) => ExecuteScreen(source: source),
              ),
            ),
          ),
        ],
      ),
      body: switch (session) {
        AsyncError(:final error) => Center(child: Text('$error')),
        AsyncData(:final value) =>
          value.reviewSet.isEmpty
              ? Center(child: Text('Nothing to review in "${source.title}".'))
              : _ReviewShell(
                  source: source,
                  state: value,
                  mode: _mode,
                  onToggleMode: _toggleMode,
                  showInfoPanel: _showInfoPanel,
                  onToggleInfoPanel: _toggleInfoPanel,
                ),
        _ => const Center(child: CircularProgressIndicator()),
      },
    );
  }
}

/// Hosts every shortcut shared by both the viewer and the grid: movement,
/// selection and bulk marking, plus the `G`/`I` toggles routed down from
/// [ReviewScreen]. Hosting these one level above [_ReviewBody]/[_ReviewGrid]
/// — rather than in each separately — is what makes "switching never loses
/// your place" trivially true: neither view is ever unmounted along with the
/// state the other needs.
class _ReviewShell extends ConsumerStatefulWidget {
  const _ReviewShell({
    required this.source,
    required this.state,
    required this.mode,
    required this.onToggleMode,
    required this.showInfoPanel,
    required this.onToggleInfoPanel,
  });

  final Source source;
  final ReviewSessionState state;

  /// Owned by [ReviewScreen], not here - the AppBar's toggle button lives
  /// above this widget, so both it and this widget's own `G` shortcut need
  /// to drive the same state.
  final ReviewViewMode mode;
  final VoidCallback onToggleMode;

  /// Owned by [ReviewScreen], not here - the AppBar's toggle button lives
  /// above this widget, so both it and this widget's own `I` shortcut need
  /// to drive the same state.
  final bool showInfoPanel;
  final VoidCallback onToggleInfoPanel;

  @override
  ConsumerState<_ReviewShell> createState() => _ReviewShellState();
}

class _ReviewShellState extends ConsumerState<_ReviewShell> {
  /// Set once the Reviewer closes the resume banner (#9) - sticky for this
  /// Session's whole time on screen, not re-shown just because some other,
  /// unrelated part of [widget.state] changed (a mark, a selection).
  bool _diffBannerDismissed = false;

  @override
  Widget build(BuildContext context) {
    final source = widget.source;
    final state = widget.state;
    final marks = ref.watch(marksProvider).value ?? const {};
    final counts = computeReviewCounts(state.reviewSet, marks);
    final notifier = ref.read(reviewSessionProvider(source).notifier);

    final diff = state.diff;
    final showDiffBanner =
        !_diffBannerDismissed &&
        diff != null &&
        (diff.added > 0 || diff.removed > 0);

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
        LogicalKeySet(LogicalKeyboardKey.keyG): widget.onToggleMode,
        LogicalKeySet(LogicalKeyboardKey.keyI): widget.onToggleInfoPanel,
        LogicalKeySet(LogicalKeyboardKey.meta, LogicalKeyboardKey.enter): () =>
            Navigator.of(context).push(
              MaterialPageRoute<void>(
                builder: (_) => ExecuteScreen(source: source),
              ),
            ),
      },
      // No Focus here: CallbackShortcuts dispatches by walking UP from
      // whichever node actually holds focus, so the autofocus Focus must sit
      // *below* this (and below _ReviewBody's own zoom CallbackShortcuts)
      // for both to be real ancestors of it — see _ReviewBody/_ReviewGrid,
      // each of which owns its own autofocus Focus for exactly that reason.
      child: Column(
        children: [
          if (showDiffBanner)
            _SessionDiffBanner(
              diff: diff,
              onDismiss: () => setState(() => _diffBannerDismissed = true),
            ),
          Expanded(
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    children: [
                      Expanded(
                        child: switch (widget.mode) {
                          ReviewViewMode.viewer => _ReviewBody(
                            source: source,
                            state: state,
                          ),
                          ReviewViewMode.grid => _ReviewGrid(
                            source: source,
                            state: state,
                          ),
                        },
                      ),
                      // Wrap, not Row: the info panel (#10) can narrow this
                      // bar's available width enough that a Row would
                      // overflow rather than show both counts in full.
                      Wrap(
                        children: [
                          _CountsBar(counts: counts),
                          _SelectionBar(count: state.selectedIndices.length),
                        ],
                      ),
                    ],
                  ),
                ),
                if (widget.showInfoPanel) _AssetInfoPanel(entry: state.current),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// "12 new, 3 gone" on a resumed Session (#9) - what changed in [diff] since
/// this Session was last opened. Dismissal is owned by the caller
/// ([_ReviewShellState]), not this widget: it's a one-way "I've seen this"
/// per Session, not something that reappears on its own.
class _SessionDiffBanner extends StatelessWidget {
  const _SessionDiffBanner({required this.diff, required this.onDismiss});

  final SessionDiff diff;
  final VoidCallback onDismiss;

  @override
  Widget build(BuildContext context) => Material(
    color: Theme.of(context).colorScheme.secondaryContainer,
    child: Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      child: Row(
        children: [
          Expanded(
            child: Text(
              '${diff.added} new, ${diff.removed} gone since you last '
              'reviewed this.',
              key: const Key('session-diff-banner-text'),
            ),
          ),
          IconButton(
            key: const Key('session-diff-banner-dismiss'),
            icon: const Icon(Icons.close),
            tooltip: 'Dismiss',
            onPressed: onDismiss,
          ),
        ],
      ),
    ),
  );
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
  const _ReviewBody({required this.source, required this.state});

  final Source source;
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

  /// The current video Asset's player — null for a photo, or before one has
  /// been built for whatever video Asset just became current.
  VideoPlayback? _video;

  /// Which Asset [_video] was built for, so a rebuild triggered by something
  /// unrelated (a new mark, a selection change) doesn't tear down and rebuild
  /// the player it already has.
  String? _videoAssetId;

  /// Whether [VideoPlayback.open] has been called yet for [_videoAssetId] —
  /// [videoSourceProvider] resolves asynchronously, so `build` can run once
  /// before the URL is known and again once it is; this guards against
  /// calling `open` a second time on that later rebuild.
  bool _videoOpened = false;

  static const _scrubStep = Duration(seconds: 5);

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
    _teardownVideo();
    super.dispose();
  }

  /// Builds a player for [entry] if it is a video Asset this hasn't already
  /// built one for; tears the previous one down first — stopping its
  /// playback (#6) — whether that's because the Reviewer moved off a video
  /// entirely or straight on to a different one.
  void _syncVideo(ReviewEntry entry) {
    if (entry.mediaType != AssetType.video) {
      _teardownVideo();
      return;
    }
    if (_videoAssetId == entry.assetId) return;
    _teardownVideo();
    _videoAssetId = entry.assetId;
    _video = ref.read(videoPlaybackFactoryProvider)();
  }

  void _teardownVideo() {
    final video = _video;
    _video = null;
    _videoAssetId = null;
    _videoOpened = false;
    if (video != null) unawaited(video.dispose());
  }

  /// `K`: a no-op on a photo, since [_video] is only ever non-null while a
  /// video Asset is current.
  void _togglePlayPause() => unawaited(_video?.playOrPause());

  /// `M`: a no-op on a photo, same as [_togglePlayPause].
  void _toggleMute() => unawaited(_video?.toggleMute());

  /// `J`/`L`: a no-op on a photo, same as [_togglePlayPause]. The
  /// accumulate-from-last-known-position/clamp invariant lives behind
  /// [VideoPlayback.seekRelative] itself (see ADR-0007).
  void _scrub(Duration delta) => unawaited(_video?.seekRelative(delta));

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
    final source = widget.source;
    final state = widget.state;
    final entry = state.current;
    final owner = state.ownerOf(entry.ownerId);
    final marks = ref.watch(marksProvider).value ?? const {};
    final notifier = ref.read(reviewSessionProvider(source).notifier);

    _syncVideo(entry);

    // Zoom and video transport (K/J/L/M) are the only bindings still local to
    // the viewer — movement, selection and bulk marking (`space` included)
    // are shared with the grid and live on _ReviewShell, and never touch
    // playback. CallbackShortcuts dispatches by walking UP from the focused
    // node's ancestors, so the autofocus Focus has to be the innermost thing
    // here: _ReviewShell's shared CallbackShortcuts and this one both need
    // to be true ancestors of it, not the other way round.
    return CallbackShortcuts(
      bindings: {
        LogicalKeySet(LogicalKeyboardKey.equal): _zoomIn,
        LogicalKeySet(LogicalKeyboardKey.minus): _zoomOut,
        LogicalKeySet(LogicalKeyboardKey.digit0): _zoomFit,
        LogicalKeySet(LogicalKeyboardKey.digit1): _zoomActual,
        LogicalKeySet(LogicalKeyboardKey.keyK): _togglePlayPause,
        LogicalKeySet(LogicalKeyboardKey.keyJ): () => _scrub(-_scrubStep),
        LogicalKeySet(LogicalKeyboardKey.keyL): () => _scrub(_scrubStep),
        LogicalKeySet(LogicalKeyboardKey.keyM): _toggleMute,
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
                    child: _buildViewer(entry, marks[entry.assetId]),
                  );
                },
              ),
            ),
            _Metadata(entry: entry, owner: owner),
            SizedBox(
              height: 96,
              child: _Filmstrip(source: source, state: state, marks: marks),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildViewer(ReviewEntry entry, MarkState? mark) {
    if (entry.mediaType == AssetType.video) {
      return _buildVideoViewer(entry, mark);
    }

    final previewAsync = ref.watch(
      previewProvider(entry.viewingAccountId, entry.assetId),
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
        ? ref.watch(originalProvider(entry.viewingAccountId, entry.assetId))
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
          if (mark?.kept ?? false) _keepBadge,
        ],
      ),
    );
  }

  /// [_syncVideo] already built [_video] for a video [entry] before this
  /// ever runs — see the call at the top of `build`.
  Widget _buildVideoViewer(ReviewEntry entry, MarkState? mark) {
    final video = _video!;

    if (!_videoOpened) {
      final sourceAsync = ref.watch(
        videoSourceProvider(entry.viewingAccountId, entry.assetId),
      );
      switch (sourceAsync) {
        case AsyncError():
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
        case AsyncData(:final value):
          _videoOpened = true;
          unawaited(video.open(value.url, value.headers));
        case AsyncLoading():
          // Resolving the Account/API key the playback URL needs (#6) — no
          // different from the photo path's own spinner while its preview
          // is in flight, below.
          return const ColoredBox(
            color: Colors.black,
            child: Center(child: CircularProgressIndicator()),
          );
      }
    }

    return ColoredBox(
      color: Colors.black,
      child: Column(
        children: [
          Expanded(
            child: Stack(
              fit: StackFit.expand,
              children: [
                video.buildOutput(),
                if (mark?.kept ?? false) _keepBadge,
              ],
            ),
          ),
          _VideoControls(
            video: video,
            onToggleMute: _toggleMute,
            onScrubBackward: () => _scrub(-_scrubStep),
            onTogglePlayPause: _togglePlayPause,
            onScrubForward: () => _scrub(_scrubStep),
          ),
        ],
      ),
    );
  }
}

/// Shown over a Kept entry in the viewer, whether it is a photo or a video.
const _keepBadge = Positioned(
  right: 16,
  top: 16,
  child: Icon(
    Icons.check_circle,
    color: Colors.greenAccent,
    size: 32,
    key: Key('keep-badge'),
  ),
);

/// Shown on a video Asset's filmstrip/grid thumbnail — the only hint a bare
/// still frame gives that `K`/`J`/`L` apply to it at all.
const _videoBadge = Positioned(
  right: 4,
  top: 4,
  child: Icon(
    Icons.play_circle_fill,
    size: 16,
    color: Colors.white,
    key: Key('video-badge'),
  ),
);

/// The mouse-driven alternative to `J`/`K`/`L`/`M` (#6): transport buttons
/// for muting, scrubbing and play/pause, and a draggable scrub bar showing
/// elapsed and total time.
class _VideoControls extends StatefulWidget {
  const _VideoControls({
    required this.video,
    required this.onToggleMute,
    required this.onScrubBackward,
    required this.onTogglePlayPause,
    required this.onScrubForward,
  });

  final VideoPlayback video;
  final VoidCallback onToggleMute;
  final VoidCallback onScrubBackward;
  final VoidCallback onTogglePlayPause;
  final VoidCallback onScrubForward;

  @override
  State<_VideoControls> createState() => _VideoControlsState();
}

class _VideoControlsState extends State<_VideoControls> {
  /// Set only while a drag is in progress, so the position stream's own
  /// updates — which keep arriving mid-drag — don't fight the thumb back to
  /// wherever playback actually is until the drag commits.
  Duration? _dragPosition;

  @override
  void didUpdateWidget(_VideoControls oldWidget) {
    super.didUpdateWidget(oldWidget);
    // A different VideoPlayback instance means the Reviewer moved on to a
    // different video Asset — belt-and-suspenders against a drag tracked
    // against the old one surviving onto the new one's display, should a
    // future change ever make this widget's shape stay the same across a
    // switch (today it doesn't: the loading spinner above briefly swaps the
    // whole subtree on every switch, which already discards this State).
    if (oldWidget.video != widget.video) {
      _dragPosition = null;
    }
  }

  @override
  Widget build(BuildContext context) => StreamBuilder<Duration>(
    stream: widget.video.positionStream,
    initialData: widget.video.position,
    builder: (context, positionSnapshot) => StreamBuilder<Duration>(
      stream: widget.video.durationStream,
      initialData: widget.video.duration,
      builder: (context, durationSnapshot) {
        final duration = durationSnapshot.data ?? Duration.zero;
        final position =
            _dragPosition ?? positionSnapshot.data ?? Duration.zero;
        final maxMs = duration.inMilliseconds.toDouble();
        final hasDuration = maxMs > 0;
        final valueMs = position.inMilliseconds.toDouble().clamp(
          0.0,
          hasDuration ? maxMs : 0.0,
        );

        return Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                StreamBuilder<bool>(
                  stream: widget.video.mutedStream,
                  initialData: widget.video.muted,
                  builder: (context, mutedSnapshot) => IconButton(
                    key: const Key('video-mute-button'),
                    icon: Icon(
                      (mutedSnapshot.data ?? true)
                          ? Icons.volume_off
                          : Icons.volume_up,
                    ),
                    tooltip: 'Mute / unmute (M)',
                    onPressed: widget.onToggleMute,
                  ),
                ),
                IconButton(
                  key: const Key('video-scrub-back-button'),
                  icon: const Icon(Icons.replay_5),
                  tooltip: 'Scrub backward (J)',
                  onPressed: widget.onScrubBackward,
                ),
                StreamBuilder<bool>(
                  stream: widget.video.playingStream,
                  initialData: widget.video.playing,
                  builder: (context, playingSnapshot) => IconButton(
                    key: const Key('video-play-pause-button'),
                    icon: Icon(
                      (playingSnapshot.data ?? false)
                          ? Icons.pause
                          : Icons.play_arrow,
                    ),
                    tooltip: 'Play / pause (K)',
                    onPressed: widget.onTogglePlayPause,
                  ),
                ),
                IconButton(
                  key: const Key('video-scrub-forward-button'),
                  icon: const Icon(Icons.forward_5),
                  tooltip: 'Scrub forward (L)',
                  onPressed: widget.onScrubForward,
                ),
              ],
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
              child: Row(
                children: [
                  Text(_formatVideoDuration(position)),
                  Expanded(
                    child: Slider(
                      key: const Key('video-scrub-bar'),
                      value: valueMs,
                      max: hasDuration ? maxMs : 1.0,
                      onChanged: !hasDuration
                          ? null
                          : (value) => setState(
                              () => _dragPosition = Duration(
                                milliseconds: value.round(),
                              ),
                            ),
                      onChangeEnd: !hasDuration
                          ? null
                          : (value) {
                              unawaited(
                                widget.video.seek(
                                  Duration(milliseconds: value.round()),
                                ),
                              );
                              setState(() => _dragPosition = null);
                            },
                    ),
                  ),
                  Text(_formatVideoDuration(duration)),
                ],
              ),
            ),
          ],
        );
      },
    ),
  );
}

/// `3:07`, or `1:03:07` past an hour.
String _formatVideoDuration(Duration duration) {
  final hours = duration.inHours;
  final minutes = duration.inMinutes.remainder(60).toString().padLeft(2, '0');
  final seconds = duration.inSeconds.remainder(60).toString().padLeft(2, '0');
  return hours > 0 ? '$hours:$minutes:$seconds' : '$minutes:$seconds';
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
  /// Source — falling back to the raw id keeps that an inert edge case
  /// rather than a crash if it ever did.
  final Owner? owner;

  @override
  Widget build(BuildContext context) {
    final ownerLabel = switch (owner) {
      null => entry.ownerId,
      Owner(hasAccount: true, :final displayName) => displayName,
      Owner(:final displayName) => '$displayName (no Account)',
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

/// The fuller per-Asset info panel (#10): full EXIF, GPS/location, file size
/// and original path, recognised people and Album membership - everything
/// [_Metadata] doesn't already show at a glance. Toggled with `I`, docked on
/// the right of the viewer/grid regardless of which [ReviewViewMode] is on
/// screen, since "the current Asset" means the same thing in either.
class _AssetInfoPanel extends ConsumerWidget {
  const _AssetInfoPanel({required this.entry});

  final ReviewEntry entry;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final detailAsync = ref.watch(
      assetDetailProvider(entry.viewingAccountId, entry.assetId),
    );
    final albumsAsync = ref.watch(
      assetAlbumsProvider(entry.viewingAccountId, entry.assetId),
    );

    return Container(
      key: const Key('asset-info-panel'),
      width: 320,
      decoration: BoxDecoration(
        color: Theme.of(context).colorScheme.surface,
        border: Border(
          left: BorderSide(color: Theme.of(context).colorScheme.outlineVariant),
        ),
      ),
      child: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Text('Info', style: Theme.of(context).textTheme.titleMedium),
          const SizedBox(height: 16),
          switch (detailAsync) {
            AsyncError() => const Text(
              'Could not load full details.',
              key: Key('asset-info-error'),
            ),
            AsyncData(:final value) => _DetailSections(detail: value),
            _ => const Center(child: CircularProgressIndicator()),
          },
          const Divider(height: 32),
          Text('Albums', style: Theme.of(context).textTheme.titleSmall),
          const SizedBox(height: 8),
          switch (albumsAsync) {
            AsyncError() => const Text(
              'Could not load Albums.',
              key: Key('asset-info-albums-error'),
            ),
            AsyncData(:final value) => _AlbumList(
              albums: value,
              viewingAccountId: entry.viewingAccountId,
            ),
            _ => const LinearProgressIndicator(),
          },
        ],
      ),
    );
  }
}

/// One `label: value` line in the info panel - null values are the caller's
/// concern to filter out before building this.
class _InfoRow extends StatelessWidget {
  const _InfoRow(this.label, this.value);

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 2),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SizedBox(
          width: 100,
          child: Text(label, style: Theme.of(context).textTheme.bodySmall),
        ),
        Expanded(child: Text(value)),
      ],
    ),
  );
}

/// [ImmichAssetDetail]'s fields, laid out as the rows the issue's acceptance
/// criteria ask for: dimensions, ISO/aperture/shutter/lens, GPS/location,
/// file size and original path, and recognised people.
class _DetailSections extends StatelessWidget {
  const _DetailSections({required this.detail});

  final ImmichAssetDetail detail;

  @override
  Widget build(BuildContext context) {
    final dimensions = detail.width != null && detail.height != null
        ? '${detail.width} × ${detail.height}'
        : null;
    final aperture = detail.fNumber != null
        ? 'f/${detail.fNumber!.toStringAsFixed(1)}'
        : null;
    final focalLength = detail.focalLength != null
        ? '${detail.focalLength!.toStringAsFixed(0)} mm'
        : null;
    final gps = detail.hasGps
        ? '${detail.latitude!.toStringAsFixed(5)}, ${detail.longitude!.toStringAsFixed(5)}'
        : null;

    return Column(
      key: const Key('asset-info-details'),
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (dimensions != null) _InfoRow('Dimensions', dimensions),
        if (detail.iso != null) _InfoRow('ISO', '${detail.iso}'),
        if (aperture != null) _InfoRow('Aperture', aperture),
        if (detail.exposureTime != null)
          _InfoRow('Shutter speed', detail.exposureTime!),
        if (focalLength != null) _InfoRow('Focal length', focalLength),
        if (detail.lensModel != null) _InfoRow('Lens', detail.lensModel!),
        if (detail.fileSizeInByte != null)
          _InfoRow('File size', _formatBytes(detail.fileSizeInByte!)),
        _InfoRow('Original path', detail.originalPath),
        if (gps != null) _InfoRow('GPS', gps),
        if (detail.locationLabel != null)
          _InfoRow('Location', detail.locationLabel!),
        _InfoRow(
          'People',
          detail.people.isEmpty ? 'None recognised' : detail.people.join(', '),
        ),
      ],
    );
  }
}

class _AlbumList extends StatelessWidget {
  const _AlbumList({required this.albums, required this.viewingAccountId});

  final List<ImmichAlbumSummary> albums;

  /// The Account whose key [ImmichClient.albumsContaining] was asked with -
  /// good for every Album it returned, since any member can read a shared
  /// Album's Assets (including its thumbnail) regardless of who uploaded it.
  final String viewingAccountId;

  @override
  Widget build(BuildContext context) => albums.isEmpty
      ? const Text('Not in any Album', key: Key('asset-info-no-albums'))
      : Column(
          key: const Key('asset-info-albums'),
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            for (final album in albums)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 4),
                child: Row(
                  children: [
                    _AlbumThumbnail(
                      viewingAccountId: viewingAccountId,
                      assetId: album.thumbnailAssetId,
                    ),
                    const SizedBox(width: 8),
                    Expanded(child: Text(album.name)),
                  ],
                ),
              ),
          ],
        );
}

/// An Album's representative thumbnail in the info panel's Album list, or a
/// placeholder for an empty Album (no [assetId]) or one that hasn't loaded
/// yet - the same two cases `album_browser_screen.dart`'s own `_AlbumThumbnail`
/// handles, at a smaller size to fit this list.
class _AlbumThumbnail extends ConsumerWidget {
  const _AlbumThumbnail({
    required this.viewingAccountId,
    required this.assetId,
  });

  final String viewingAccountId;
  final String? assetId;

  static const _size = 40.0;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final assetId = this.assetId;
    if (assetId == null) return _placeholder(context);

    final thumbnail = ref.watch(thumbnailProvider(viewingAccountId, assetId));
    return switch (thumbnail) {
      AsyncData(:final value) => ClipRRect(
        key: Key('album-thumbnail-$assetId'),
        borderRadius: BorderRadius.circular(4),
        child: Image.memory(
          _asBytes(value),
          width: _size,
          height: _size,
          fit: BoxFit.cover,
        ),
      ),
      _ => _placeholder(context),
    };
  }

  Widget _placeholder(BuildContext context) => Container(
    width: _size,
    height: _size,
    decoration: BoxDecoration(
      color: Theme.of(context).colorScheme.surfaceContainerHighest,
      borderRadius: BorderRadius.circular(4),
    ),
    child: const Icon(Icons.photo_album_outlined, size: 20),
  );
}

/// `"1.2 MB"` etc, binary (1024-based) units - matching how Immich's own web
/// Info panel shows file size.
String _formatBytes(int bytes) {
  const units = ['B', 'KB', 'MB', 'GB', 'TB'];
  var value = bytes.toDouble();
  var unitIndex = 0;
  while (value >= 1024 && unitIndex < units.length - 1) {
    value /= 1024;
    unitIndex++;
  }
  final formatted = unitIndex == 0
      ? value.toStringAsFixed(0)
      : value.toStringAsFixed(1);
  return '$formatted ${units[unitIndex]}';
}

class _Filmstrip extends ConsumerStatefulWidget {
  const _Filmstrip({
    required this.source,
    required this.state,
    required this.marks,
  });

  final Source source;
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
        (widget.state.currentIndex * _tileExtent) -
        (viewport - _tileExtent) / 2;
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
    final source = widget.source;
    final notifier = ref.read(reviewSessionProvider(source).notifier);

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
          thumbnailProvider(entry.viewingAccountId, entry.assetId),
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
          onTap: () => _applySelectionGesture(
            selectionGestureFor(
              isMetaPressed: HardwareKeyboard.instance.isMetaPressed,
              isShiftPressed: HardwareKeyboard.instance.isShiftPressed,
            ),
            notifier,
            absoluteIndex,
          ),
          // Right-click an unselected thumbnail to act on just it, same
          // "right-click selects first" convention as the grid; right-click
          // one already in the selection to act on the whole thing.
          onSecondaryTapUp: (details) {
            if (!widget.state.selectedIndices.contains(absoluteIndex)) {
              _applySelectionGesture(
                SelectionGesture.replace,
                notifier,
                absoluteIndex,
              );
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
                    ? Theme.of(context).colorScheme.primary
                          .withValues(alpha: 0.6)
                    : Colors.transparent,
                width: 3,
              ),
            ),
            child: Stack(
              fit: StackFit.expand,
              children: [
                _ReviewTileOverlay(
                  thumbnail: thumbnail,
                  mark: mark,
                  isSelected: isSelected,
                  selectedKey: const Key('filmstrip-tile-selected'),
                  isStacked: entry.isStacked,
                  mediaType: entry.mediaType,
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}

/// The badge/tint `Stack` shared by a filmstrip tile and a grid tile: the
/// thumbnail itself, the Review State tint, the Selection tint (keyed
/// separately per caller so each screen's tests can find their own), and the
/// kept/discard/stacked/video badges. Everything a tile needs *besides* this
/// — sizing, margin, border, per-tile gestures — differs enough between the
/// filmstrip and the grid that it stays with each caller rather than being
/// absorbed here too.
class _ReviewTileOverlay extends StatelessWidget {
  const _ReviewTileOverlay({
    required this.thumbnail,
    required this.mark,
    required this.isSelected,
    required this.selectedKey,
    required this.isStacked,
    required this.mediaType,
  });

  final AsyncValue<List<int>> thumbnail;
  final MarkState mark;
  final bool isSelected;
  final Key selectedKey;
  final bool isStacked;
  final AssetType mediaType;

  @override
  Widget build(BuildContext context) {
    return Stack(
      fit: StackFit.expand,
      children: [
        switch (thumbnail) {
          AsyncData(:final value) => Image.memory(
            _asBytes(value),
            fit: BoxFit.cover,
          ),
          _ => const ColoredBox(color: Colors.black12),
        },
        // A translucent overlay — a channel independent of the current-entry
        // border drawn by the caller — shows Review State at a glance.
        if (mark.reviewed)
          ColoredBox(
            color: mark.kept
                ? Colors.green.withValues(alpha: 0.35)
                : Colors.black.withValues(alpha: 0.45),
          ),
        // A second, independent channel for the Selection: shift+arrows/
        // cmd+click/a rubber-band drag can select more than one entry, and
        // that selection must stay visible here too, not just on whichever
        // one is current.
        if (isSelected)
          ColoredBox(
            key: selectedKey,
            color: Theme.of(context).colorScheme.primary.withValues(alpha: 0.4),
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
        if (isStacked)
          const Positioned(
            right: 4,
            bottom: 4,
            child: Icon(
              Icons.collections_outlined,
              size: 16,
              key: Key('stacked-badge'),
            ),
          ),
        if (mediaType == AssetType.video) _videoBadge,
      ],
    );
  }
}

/// The whole Review Set at grid scale (#5): a virtualized, scrollable grid
/// where cmd+click, shift+arrow (handled one level up, by `_ReviewShell`)
/// and a rubber-band drag all work the same selection as the viewer.
class _ReviewGrid extends ConsumerStatefulWidget {
  const _ReviewGrid({required this.source, required this.state});

  final Source source;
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

  int _indexAtContent(Offset point) => indexAtPoint(
    point,
    columnCount: _columnCount,
    tileExtent: _targetTileExtent,
    itemCount: widget.state.reviewSet.length,
  );

  void _onPanDown(DragDownDetails details) {
    final point = _toContent(details.localPosition);
    final notifier = ref.read(reviewSessionProvider(widget.source).notifier);
    final gesture = selectionGestureFor(
      isMetaPressed: HardwareKeyboard.instance.isMetaPressed,
      isShiftPressed: HardwareKeyboard.instance.isShiftPressed,
    );
    if (gesture != SelectionGesture.replace) {
      _dragStart = null;
      _applySelectionGesture(gesture, notifier, _indexAtContent(point));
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

    final notifier = ref.read(reviewSessionProvider(widget.source).notifier);
    if (rect.width < _clickThreshold && rect.height < _clickThreshold) {
      _applySelectionGesture(
        SelectionGesture.replace,
        notifier,
        _indexAtContent(start),
      );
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
    final notifier = ref.read(reviewSessionProvider(widget.source).notifier);
    final index = _indexAtContent(_toContent(details.localPosition));
    if (!widget.state.selectedIndices.contains(index)) {
      _applySelectionGesture(SelectionGesture.replace, notifier, index);
    }
    showSelectionContextMenu(context, details.globalPosition, notifier);
  }

  @override
  Widget build(BuildContext context) {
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
                      _tile(context, state, index, marks),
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
    ReviewSessionState state,
    int index,
    Map<String, MarkState> marks,
  ) {
    final entry = state.reviewSet.entries[index];
    final mark = marks[entry.assetId] ?? MarkState.unreviewed;
    final isCurrent = index == state.currentIndex;
    final isSelected = state.selectedIndices.contains(index);
    final thumbnail = ref.watch(
      thumbnailProvider(entry.viewingAccountId, entry.assetId),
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
      child: _ReviewTileOverlay(
        thumbnail: thumbnail,
        mark: mark,
        isSelected: isSelected,
        selectedKey: const Key('grid-tile-selected'),
        isStacked: entry.isStacked,
        mediaType: entry.mediaType,
      ),
    );
  }
}
