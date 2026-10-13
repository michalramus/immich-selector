import 'dart:async';

import 'package:flutter/widgets.dart';

/// What the Review screen needs from a video player, standing between it and
/// media_kit the way [HttpTransport] stands between [ImmichClient] and the
/// network (see `core/immich/transport.dart`).
///
/// Unlike the HTTP seam, this one exists purely for testability: media_kit's
/// `Player` talks to libmpv over FFI rather than a Flutter method channel, so
/// `flutter_test`'s binary-messenger mocking — the trick that lets
/// `ApiKeyStore` stay unabstracted in tests — cannot reach it, and
/// constructing a real `Player` throws outright outside a built app bundle
/// (see ADR-0007).
abstract class VideoPlayback {
  /// How far into the clip playback currently is.
  Duration get position;

  /// Live updates of [position], for a scrub bar to follow without polling.
  Stream<Duration> get positionStream;

  /// The clip's total length — [Duration.zero] until the media has loaded
  /// enough to know it.
  Duration get duration;

  /// Live updates of [duration] — fires once the length becomes known.
  Stream<Duration> get durationStream;

  /// Whether playback is currently running — the on-screen play/pause
  /// button's icon follows this, same as `K`'s own effect.
  bool get playing;

  /// Live updates of [playing].
  Stream<bool> get playingStream;

  /// Whether audio is currently silenced. Every [VideoPlaybackFactory] call
  /// starts a fresh player muted (#6) — this exists so the Reviewer can lift
  /// that for the clip actually on screen, not to change the muted-by-default
  /// landing behaviour itself.
  bool get muted;

  /// Live updates of [muted].
  Stream<bool> get mutedStream;

  /// Opens [url] for muted, looping, autoplaying playback (#6), carrying
  /// [headers] — Immich's `x-api-key` has no query-parameter form.
  Future<void> open(Uri url, Map<String, String> headers);

  /// `K`: pauses if playing, resumes if paused.
  Future<void> playOrPause();

  /// `M`: unmutes if muted, mutes if not.
  Future<void> toggleMute();

  /// The scrub bar: jumps straight to an absolute [position]. Updates the
  /// tracking [seekRelative] relies on immediately — before [performSeek]
  /// even starts — so a `J`/`L` press that lands right after a drag resumes
  /// from where the drag just sent things, not from whatever [position] last
  /// read, which a real player can still be reporting asynchronously. A
  /// caller landing here directly (a drag gesture, which already has its own
  /// target in hand) is still expected to clamp to `[Duration.zero,
  /// duration]` itself.
  Future<void> seek(Duration position) {
    _ensureTrackingPosition();
    _lastKnownPosition = position;
    return performSeek(position);
  }

  /// Implementers perform the actual seek here, not by overriding [seek]
  /// itself — [seek] already owns updating [seekRelative]'s tracking, and an
  /// override of [seek] would bypass that.
  @protected
  Future<void> performSeek(Duration position);

  /// `J`/`L`: seeks by [delta] from wherever the last [seek]/[seekRelative]
  /// left things — not from [position] read fresh, since media_kit only
  /// reports a real seek's new position asynchronously on its own timer, and
  /// reading [position] on every press would have two rapid presses both
  /// read the same stale value and both seek to the same target instead of
  /// accumulating. Clamped to `[Duration.zero, duration]` so a held key can't
  /// seek past either end.
  Future<void> seekRelative(Duration delta) {
    _ensureTrackingPosition();
    final target = _lastKnownPosition + delta;
    final clamped = target < Duration.zero
        ? Duration.zero
        : (duration > Duration.zero && target > duration ? duration : target);
    _lastKnownPosition = clamped;
    return performSeek(clamped);
  }

  Duration _lastKnownPosition = Duration.zero;
  StreamSubscription<Duration>? _positionTrackingSub;

  void _ensureTrackingPosition() {
    if (_positionTrackingSub != null) return;
    _lastKnownPosition = position;
    _positionTrackingSub = positionStream.listen(
      (position) => _lastKnownPosition = position,
    );
  }

  /// The widget that actually shows the picture — real decoded frames in
  /// production, nothing a fake needs to render for a test to drive the
  /// keymap or assert on the commands above.
  Widget buildOutput();

  /// Releases the underlying player. Idempotent: safe to call on something
  /// already disposed, since [VideoPlaybackFactory] callers do this both on
  /// moving off a video and on the widget's own disposal. Cancels
  /// [seekRelative]'s tracking itself, so implementers only need
  /// [disposeImpl] for their own resources — there's no separate step to
  /// remember.
  Future<void> dispose() async {
    await _positionTrackingSub?.cancel();
    _positionTrackingSub = null;
    await disposeImpl();
  }

  /// Implementers release their own resources here, not by overriding
  /// [dispose] itself — see [dispose]'s own doc.
  @protected
  Future<void> disposeImpl();
}

/// Builds a fresh [VideoPlayback] — one per Asset landed on, never reused
/// across Assets. Lets tests substitute a fake with no native player behind
/// it at all.
typedef VideoPlaybackFactory = VideoPlayback Function();
