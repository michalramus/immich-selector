import 'immich_asset.dart';

/// A Stack's full membership, as `GET /stacks/{id}` describes it.
///
/// An Album, search or timeline result names only a Stack's primary; this is
/// what every member — the rest of a burst, a RAW+JPEG pair — is fetched
/// through (ADR-0005).
class ImmichStack {
  const ImmichStack({
    required this.id,
    required this.primaryAssetId,
    required this.assets,
  });

  factory ImmichStack.fromJson(Map<String, Object?> json) => ImmichStack(
    id: json['id']! as String,
    primaryAssetId: json['primaryAssetId']! as String,
    assets: (json['assets']! as List<Object?>)
        .cast<Map<String, Object?>>()
        .map(ImmichAsset.fromJson)
        .toList(),
  );

  final String id;
  final String primaryAssetId;
  final List<ImmichAsset> assets;
}
