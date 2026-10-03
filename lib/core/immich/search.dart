import 'immich_asset.dart';

/// One page of a metadata search: Immich's current `filter`+`cursor` form,
/// the only way to fetch an Album's Assets - `GET /albums/{id}` carries no
/// `assets` field at all, despite once having one.
class ImmichSearchPage {
  const ImmichSearchPage({required this.assets, required this.nextCursor});

  factory ImmichSearchPage.fromJson(Map<String, Object?> json) {
    final page = json['assets']! as Map<String, Object?>;
    return ImmichSearchPage(
      assets: (page['items']! as List<Object?>)
          .cast<Map<String, Object?>>()
          .map(ImmichAsset.fromJson)
          .toList(),
      nextCursor: page['nextCursor'] as String?,
    );
  }

  final List<ImmichAsset> assets;

  /// Pass this back as the next call's cursor; null means this was the last
  /// page.
  final String? nextCursor;
}
