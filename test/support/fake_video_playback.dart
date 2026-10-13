import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:immich_selector/features/review/video_playback.dart';

/// Stands in for [VideoPlayback] in tests — no native player behind it at
/// all, since a real `media_kit` `Player` cannot be constructed under
/// `flutter test` (ADR-0007). Records every command it was asked to carry
/// out, so a test can assert on what the keymap actually did.
class FakeVideoPlayback extends VideoPlayback {
  /// Matches [MediaKitVideoPlayback]'s own constructor shape, so the same
  /// `VideoPlaybackFactory` closure a production provider builds — baking in
  /// whatever the "default to unmuted" setting currently says — can be
  /// pointed at this fake in a test without a separate code path.
  FakeVideoPlayback({bool initiallyMuted = true}) : _muted = initiallyMuted;

  Uri? openedUrl;
  Map<String, String>? openedHeaders;
  int playOrPauseCalls = 0;
  final seeks = <Duration>[];
  bool disposed = false;

  Duration _position = Duration.zero;
  bool _playing = false;
  bool _muted;

  /// A clip long enough for J/L scrubbing and clamping to be meaningfully
  /// exercised, known from the start rather than only after an `open`, since
  /// nothing here actually decodes a file to learn it.
  final Duration _duration = const Duration(seconds: 30);

  final _positionController = StreamController<Duration>.broadcast();
  final _durationController = StreamController<Duration>.broadcast();
  final _playingController = StreamController<bool>.broadcast();
  final _mutedController = StreamController<bool>.broadcast();

  @override
  Duration get position => _position;

  @override
  Stream<Duration> get positionStream => _positionController.stream;

  @override
  Duration get duration => _duration;

  @override
  Stream<Duration> get durationStream => _durationController.stream;

  @override
  bool get playing => _playing;

  @override
  Stream<bool> get playingStream => _playingController.stream;

  @override
  bool get muted => _muted;

  @override
  Stream<bool> get mutedStream => _mutedController.stream;

  @override
  Future<void> open(Uri url, Map<String, String> headers) async {
    openedUrl = url;
    openedHeaders = headers;
  }

  @override
  Future<void> playOrPause() async {
    playOrPauseCalls++;
    _playing = !_playing;
    _playingController.add(_playing);
  }

  @override
  Future<void> toggleMute() async {
    _muted = !_muted;
    _mutedController.add(_muted);
  }

  @override
  Future<void> performSeek(Duration position) async {
    seeks.add(position);
    _position = position;
    _positionController.add(position);
  }

  @override
  Widget buildOutput() => const ColoredBox(
    color: Color(0xFF000000),
    key: Key('fake-video-output'),
  );

  @override
  Future<void> dispose() async {
    await cancelPositionTracking();
    disposed = true;
    await _positionController.close();
    await _durationController.close();
    await _playingController.close();
    await _mutedController.close();
  }
}
