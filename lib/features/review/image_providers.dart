import 'package:riverpod_annotation/riverpod_annotation.dart';

import '../../core/cache/cache_providers.dart';
import '../../core/immich/immich_client.dart';
import '../accounts/accounts_providers.dart';

part 'image_providers.g.dart';

/// Fetches one Asset's media through the disk cache, using whichever
/// configured Account can see it.
///
/// Deliberately keyed on [viewingAccountId] + [assetId] rather than on a
/// [ReviewSession] instance: a filmstrip entry already has both at hand, and
/// this keeps every thumbnail/preview request independently cacheable and
/// retryable instead of coupling it to one Session's lifetime.
Future<List<int>> _fetch(
  Ref ref,
  String viewingAccountId,
  String assetId,
  ThumbnailSize size,
) async {
  final accounts = ref.watch(accountsServiceProvider);
  final serverUrl = await accounts.serverUrl();
  final apiKey = await accounts.apiKeyFor(viewingAccountId);
  if (serverUrl == null || apiKey == null) {
    throw StateError('No usable Account to fetch Asset $assetId\'s media with.');
  }

  final client = ref.watch(immichClientFactoryProvider)(Uri.parse(serverUrl));
  final cache = await ref.watch(diskImageCacheProvider.future);
  return cache.getOrFetch(
    '$assetId.${size.name}',
    () => client.thumbnailBytes(apiKey: apiKey, assetId: assetId, size: size),
  );
}

/// Thumbnail-size bytes for the filmstrip.
@riverpod
Future<List<int>> thumbnail(Ref ref, String viewingAccountId, String assetId) =>
    _fetch(ref, viewingAccountId, assetId, ThumbnailSize.thumbnail);

/// Preview-size bytes for the viewer.
@riverpod
Future<List<int>> preview(Ref ref, String viewingAccountId, String assetId) =>
    _fetch(ref, viewingAccountId, assetId, ThumbnailSize.preview);
