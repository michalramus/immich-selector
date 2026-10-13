import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';

import 'video_playback.dart';

/// The volume [toggleMute] restores on unmuting — fixed rather than a
/// Reviewer-adjustable level, since nothing here offers a volume slider.
const _unmutedVolume = 100.0;

/// The production [VideoPlayback]: a real media_kit `Player`, looping the
/// moment it exists so opening a clip never has to race that setting
/// against autoplay starting.
class MediaKitVideoPlayback extends VideoPlayback {
  /// [initiallyMuted] is the volume every fresh video lands at. #6 asks for
  /// this to default to muted so a first-run Reviewer never gets surprised
  /// by sound; the Settings toggle this is wired from (see
  /// `defaultVideoMutedProvider`) lets a Reviewer who wants audio by default
  /// change that, without touching anything else about autoplay/loop.
  MediaKitVideoPlayback({bool initiallyMuted = true}) : _player = Player() {
    // Fire-and-forget: nothing plays until `open` below, so there is no
    // window where either setting could be observed not-yet-applied.
    unawaited(_player.setVolume(initiallyMuted ? 0 : _unmutedVolume));
    unawaited(_player.setPlaylistMode(PlaylistMode.single));
    _controller = VideoController(_player);
  }

  final Player _player;
  late final VideoController _controller;

  @override
  Duration get position => _player.state.position;

  @override
  Stream<Duration> get positionStream => _player.stream.position;

  @override
  Duration get duration => _player.state.duration;

  @override
  Stream<Duration> get durationStream => _player.stream.duration;

  @override
  bool get playing => _player.state.playing;

  @override
  Stream<bool> get playingStream => _player.stream.playing;

  @override
  bool get muted => _player.state.volume <= 0;

  @override
  Stream<bool> get mutedStream =>
      _player.stream.volume.map((volume) => volume <= 0);

  @override
  Future<void> open(Uri url, Map<String, String> headers) =>
      _player.open(Media(url.toString(), httpHeaders: headers));

  @override
  Future<void> playOrPause() => _player.playOrPause();

  @override
  Future<void> toggleMute() =>
      _player.setVolume(muted ? _unmutedVolume : 0);

  @override
  Future<void> performSeek(Duration position) => _player.seek(position);

  @override
  Widget buildOutput() => Video(controller: _controller, controls: null);

  @override
  Future<void> dispose() async {
    await cancelPositionTracking();
    await _player.dispose();
  }
}
