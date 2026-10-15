import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:immich_selector/features/review/video_playback.dart';

import '../../support/fake_video_playback.dart';

/// Simulates a real player (media_kit) whose [position] getter keeps
/// reporting the pre-seek value until [positionStream] ticks — unlike
/// [FakeVideoPlayback], which updates [position] synchronously on every
/// seek, so it can't reproduce the race `seek`'s own tracking update guards
/// against.
class _StalePositionVideoPlayback extends VideoPlayback {
  final _reportedPosition = Duration.zero;
  final seeks = <Duration>[];

  @override
  Duration get position => _reportedPosition;

  @override
  Stream<Duration> get positionStream => const Stream.empty();

  @override
  Duration get duration => const Duration(seconds: 30);

  @override
  Stream<Duration> get durationStream => const Stream.empty();

  @override
  bool get playing => false;

  @override
  Stream<bool> get playingStream => const Stream.empty();

  @override
  bool get muted => false;

  @override
  Stream<bool> get mutedStream => const Stream.empty();

  @override
  Future<void> open(Uri url, Map<String, String> headers) async {}

  @override
  Future<void> playOrPause() async {}

  @override
  Future<void> toggleMute() async {}

  @override
  Future<void> performSeek(Duration position) async {
    seeks.add(position);
    // Deliberately does not update _reportedPosition, simulating a seek
    // whose async completion hasn't landed yet.
  }

  @override
  Widget buildOutput() => const SizedBox.shrink();

  @override
  Future<void> disposeImpl() async {}
}

void main() {
  group('VideoPlayback.seek', () {
    test('a seekRelative right after resumes from the seek, not a stale position read', () async {
      final video = _StalePositionVideoPlayback();

      await video.seek(const Duration(seconds: 20));
      await video.seekRelative(const Duration(seconds: 5));

      expect(video.seeks, [
        const Duration(seconds: 20),
        const Duration(seconds: 25),
      ]);
    });
  });

  group('VideoPlayback.seekRelative', () {
    test(
      'accumulates rapid relative seeks instead of racing position',
      () async {
        final video = FakeVideoPlayback();

        await video.seekRelative(const Duration(seconds: 5));
        await video.seekRelative(const Duration(seconds: 5));

        expect(video.seeks, [
          const Duration(seconds: 5),
          const Duration(seconds: 10),
        ]);
      },
    );

    test('clamps at Duration.zero', () async {
      final video = FakeVideoPlayback();

      await video.seekRelative(const Duration(seconds: -5));

      expect(video.seeks, [Duration.zero]);
    });

    test('clamps at the clip duration', () async {
      final video = FakeVideoPlayback();

      await video.seekRelative(const Duration(seconds: 25));
      await video.seekRelative(const Duration(seconds: 25));

      expect(video.seeks, [const Duration(seconds: 25), video.duration]);
    });

    test(
      'tracks positions reported by the stream, not only its own seeks',
      () async {
        final video = FakeVideoPlayback();

        await video.seek(const Duration(seconds: 12));
        await video.seekRelative(const Duration(seconds: 3));

        expect(video.seeks.last, const Duration(seconds: 15));
      },
    );
  });
}
