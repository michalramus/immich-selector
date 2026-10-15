import 'package:riverpod_annotation/riverpod_annotation.dart';

import '../../core/immich/album.dart';
import '../../core/immich/asset_detail.dart';
import 'viewing_client.dart';

part 'asset_detail_providers.g.dart';

/// The current Asset's full detail for the info panel (#10) - fetched fresh
/// every time, never cached to disk: unlike a thumbnail, this is cheap to ask
/// Immich for again and never worth staling.
@riverpod
Future<ImmichAssetDetail> assetDetail(
  Ref ref,
  String viewingAccountId,
  String assetId,
) async {
  final (client, apiKey) = await resolveViewingClient(
    ref,
    viewingAccountId,
    assetId,
  );
  return client.assetDetail(apiKey: apiKey, assetId: assetId);
}

/// Every Album the current Asset belongs to, for the info panel (#10).
@riverpod
Future<List<ImmichAlbumSummary>> assetAlbums(
  Ref ref,
  String viewingAccountId,
  String assetId,
) async {
  final (client, apiKey) = await resolveViewingClient(
    ref,
    viewingAccountId,
    assetId,
  );
  return client.albumsContaining(apiKey: apiKey, assetId: assetId);
}
