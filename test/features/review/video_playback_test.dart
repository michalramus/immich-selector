import 'package:flutter_test/flutter_test.dart';

import '../../support/fake_video_playback.dart';

void main() {
  group('VideoPlayback.seekRelative', () {
    test('accumulates rapid relative seeks instead of racing position', () async {
      final video = FakeVideoPlayback();

      await video.seekRelative(const Duration(seconds: 5));
      await video.seekRelative(const Duration(seconds: 5));

      expect(video.seeks, [
        const Duration(seconds: 5),
        const Duration(seconds: 10),
      ]);
    });

    test('clamps at Duration.zero', () async {
      final video = FakeVideoPlayback();

      await video.seekRelative(const Duration(seconds: -5));

      expect(video.seeks, [Duration.zero]);
    });

    test('clamps at the clip duration', () async {
      final video = FakeVideoPlayback();

      await video.seekRelative(const Duration(seconds: 25));
      await video.seekRelative(const Duration(seconds: 25));

      expect(video.seeks, [
        const Duration(seconds: 25),
        video.duration,
      ]);
    });

    test('tracks positions reported by the stream, not only its own seeks', () async {
      final video = FakeVideoPlayback();

      await video.seek(const Duration(seconds: 12));
      await video.seekRelative(const Duration(seconds: 3));

      expect(video.seeks.last, const Duration(seconds: 15));
    });
  });
}
