import 'immich_asset.dart';

/// One page of a metadata search: Immich's current `filter`+`cursor` form,
/// the only way to fetch an Album's Assets - `GET /albums/{id}` carries no
/// `assets` field at all, despite once having one.
class ImmichSearchPage {
  const ImmichSearchPage({
    required this.assets,
    required this.nextCursor,
    required this.total,
  });

  factory ImmichSearchPage.fromJson(Map<String, Object?> json) {
    final page = json['assets']! as Map<String, Object?>;
    return ImmichSearchPage(
      assets: (page['items']! as List<Object?>)
          .cast<Map<String, Object?>>()
          .map(ImmichAsset.fromJson)
          .toList(),
      nextCursor: page['nextCursor'] as String?,
      total: page['total']! as int,
    );
  }

  final List<ImmichAsset> assets;

  /// Pass this back as the next call's cursor; null means this was the last
  /// page.
  final String? nextCursor;

  /// How many Assets match in total, across every page - not just this
  /// one's [assets.length].
  ///
  /// Deprecated upstream (`SearchAssetResponseDto.total`, since Immich
  /// v3.0) - parsed here because it's still part of the response shape, but
  /// nothing in this app relies on it. A match count wanted before paging
  /// through the rest goes through [ImmichClient.searchStatistics] instead.
  final int total;
}

/// A structured Immich search filter: the current (post-3.2) `filter` branch
/// shape, never the flat fields it deprecated.
///
/// Builds exactly the nested JSON `/search/metadata` expects, omitting any
/// key whose condition wasn't asked for.
class ImmichAssetFilter {
  const ImmichAssetFilter({
    this.takenAtFrom,
    this.takenAtTo,
    this.inAnyAlbum,
    this.mediaType,
    this.includeArchived = false,
    this.unratedOnly = false,
    this.hasPeople,
    this.minFileSizeBytes,
    this.favorite,
  });

  /// Inclusive lower bound on capture time, if any.
  final DateTime? takenAtFrom;

  /// Exclusive upper bound on capture time, if any.
  final DateTime? takenAtTo;

  /// Tri-state: null means any, true restricts to Assets in at least one
  /// Album, false to Assets in none.
  final bool? inAnyAlbum;

  /// Restricts to one media type; null means any.
  final AssetType? mediaType;

  /// Whether Archived Assets are included. Either way, Hidden (live-photo
  /// motion stubs) and Locked Assets are never surfaced - they were never
  /// meant to appear in a culling pass.
  final bool includeArchived;

  /// Restricts to Assets with no rating at all.
  final bool unratedOnly;

  /// Tri-state: null means any, true/false restricts to Assets with/without
  /// a recognised person.
  final bool? hasPeople;

  /// Restricts to Assets at least this many bytes, if set.
  final int? minFileSizeBytes;

  /// Tri-state: null means any, true/false restricts to favourite/
  /// non-favourite Assets.
  final bool? favorite;

  Map<String, Object?> toFilterJson() => {
    if (takenAtFrom != null || takenAtTo != null)
      'takenAt': {
        if (takenAtFrom != null) 'gte': takenAtFrom!.toUtc().toIso8601String(),
        if (takenAtTo != null) 'lt': takenAtTo!.toUtc().toIso8601String(),
      },
    if (inAnyAlbum != null) 'hasAlbums': {'eq': inAnyAlbum},
    if (mediaType != null) 'type': {'eq': assetTypeToJson(mediaType!)},
    'visibility': includeArchived
        ? {
            'in': ['timeline', 'archive'],
          }
        : {'eq': 'timeline'},
    if (unratedOnly) 'rating': {'eq': null},
    if (hasPeople != null) 'hasPeople': {'eq': hasPeople},
    if (minFileSizeBytes != null)
      'fileSizeInBytes': {'gte': minFileSizeBytes},
    if (favorite != null) 'isFavorite': {'eq': favorite},
  };
}
