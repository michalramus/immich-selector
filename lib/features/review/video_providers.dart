import 'package:riverpod_annotation/riverpod_annotation.dart';

import '../accounts/accounts_providers.dart';
import 'media_kit_video_playback.dart';
import 'video_playback.dart';
import 'viewing_client.dart';

part 'video_providers.g.dart';

/// Where to stream one video Asset's playback from, and the header Immich's
/// `x-api-key` auth needs — resolved the same way as `thumbnail`/`preview`
/// in `image_providers.dart`: whichever configured Account can see [assetId].
class VideoSource {
  const VideoSource({required this.url, required this.headers});

  final Uri url;
  final Map<String, String> headers;
}

@riverpod
Future<VideoSource> videoSource(
  Ref ref,
  String viewingAccountId,
  String assetId,
) async {
  final (client, apiKey) = await resolveViewingClient(
    ref,
    viewingAccountId,
    assetId,
  );
  return VideoSource(
    url: client.videoPlaybackUrl(assetId),
    headers: {'x-api-key': apiKey},
  );
}

/// Used when the Reviewer has never set a default-mute preference — #6's
/// own "muted on landing" requirement.
const defaultVideoMuted = true;

/// The Reviewer's configured default (muted or not) for a freshly-landed
/// video, or null to use [defaultVideoMuted]. Read by the settings screen,
/// separately from [videoPlaybackFactoryProvider] itself, same reasoning as
/// `cacheBudgetBytesProvider` in `core/cache/cache_providers.dart`.
@riverpod
Future<bool?> videoMutedSetting(Ref ref) =>
    ref.watch(appDatabaseProvider).defaultMuted();

/// How the Review screen builds a [VideoPlayback] for whichever Asset it
/// lands on. Overridden in tests with a fake factory, since the real one
/// needs libmpv (see [VideoPlayback]'s own doc comment).
///
/// Builds a [VideoPlayback] synchronously - the Review screen calls this
/// straight from `build()`, which can't await - so this can't itself await
/// [videoMutedSettingProvider]. `main()` awaits it once before the first
/// frame instead, so the `.value` read below is never racing the drift read
/// behind it; `?? defaultVideoMuted` is only a backstop for a context that
/// skips that warm-up (e.g. a test overriding this provider's dependencies
/// without going through `main()`).
@Riverpod(keepAlive: true)
VideoPlaybackFactory videoPlaybackFactory(Ref ref) {
  final muted = ref.watch(videoMutedSettingProvider).value ?? defaultVideoMuted;
  return () => MediaKitVideoPlayback(initiallyMuted: muted);
}
