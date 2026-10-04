import 'package:riverpod_annotation/riverpod_annotation.dart';

import '../../core/cache/cache_providers.dart';
import '../../core/immich/immich_client.dart';
import '../accounts/accounts_providers.dart';

part 'image_providers.g.dart';

/// Resolves the client to fetch [assetId] with — whichever configured
/// Account can see it — and caches the result of [fetch] on disk under
/// [cacheKey].
///
/// Deliberately keyed on [viewingAccountId] + [assetId] rather than on a
/// [ReviewSession] instance: a filmstrip entry already has both at hand, and
/// this keeps every thumbnail/preview/original request independently
/// cacheable and retryable instead of coupling it to one Session's lifetime.
Future<List<int>> _fetch(
  Ref ref,
  String viewingAccountId,
  String assetId,
  String cacheKey,
  Future<List<int>> Function(ImmichClient client, String apiKey) fetch,
) async {
  final accounts = ref.watch(accountsServiceProvider);
  final serverUrl = await accounts.serverUrl();
  final apiKey = await accounts.apiKeyFor(viewingAccountId);
  if (serverUrl == null || apiKey == null) {
    throw StateError('No usable Account to fetch Asset $assetId\'s media with.');
  }

  final client = ref.watch(immichClientFactoryProvider)(Uri.parse(serverUrl));
  final cache = await ref.watch(diskImageCacheProvider.future);
  return cache.getOrFetch(cacheKey, () => fetch(client, apiKey));
}

/// Thumbnail-size bytes for the filmstrip.
@riverpod
Future<List<int>> thumbnail(Ref ref, String viewingAccountId, String assetId) => _fetch(
  ref,
  viewingAccountId,
  assetId,
  '$assetId.${ThumbnailSize.thumbnail.name}',
  (client, apiKey) =>
      client.thumbnailBytes(apiKey: apiKey, assetId: assetId, size: ThumbnailSize.thumbnail),
);

/// Preview-size bytes for the viewer.
@riverpod
Future<List<int>> preview(Ref ref, String viewingAccountId, String assetId) => _fetch(
  ref,
  viewingAccountId,
  assetId,
  '$assetId.${ThumbnailSize.preview.name}',
  (client, apiKey) =>
      client.thumbnailBytes(apiKey: apiKey, assetId: assetId, size: ThumbnailSize.preview),
);

/// Full-resolution bytes, fetched only once the Reviewer zooms past 100%.
@riverpod
Future<List<int>> original(Ref ref, String viewingAccountId, String assetId) => _fetch(
  ref,
  viewingAccountId,
  assetId,
  '$assetId.original',
  (client, apiKey) => client.originalBytes(apiKey: apiKey, assetId: assetId),
);
