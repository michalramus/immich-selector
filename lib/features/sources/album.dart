/// One Owner badge on a Review Set: who contributed Assets and how many.
/// Shared by both Sources — an Album's contributors and a Timeline Query's
/// included Accounts alike.
///
/// `hasAccount` is what drives the locked-Owner warning — a Source the
/// Reviewer can see but cannot fully clear out, because this app holds no key
/// for one of its contributors.
class Owner {
  const Owner({
    required this.id,
    required this.displayName,
    required this.assetCount,
    required this.hasAccount,
  });

  /// The Immich user id. Also what an Asset's Owner is matched against.
  final String id;

  final String displayName;
  final int assetCount;
  final bool hasAccount;

  @override
  bool operator ==(Object other) =>
      other is Owner &&
      other.id == id &&
      other.displayName == displayName &&
      other.assetCount == assetCount &&
      other.hasAccount == hasAccount;

  @override
  int get hashCode => Object.hash(id, displayName, assetCount, hasAccount);

  @override
  String toString() => 'Owner($displayName: $assetCount)';
}

/// An Immich Album as this app's Album browser shows it: metadata and a
/// per-Owner breakdown, no Assets yet — those are fetched when a Review
/// Session actually starts.
class Album {
  const Album({
    required this.id,
    required this.name,
    required this.assetCount,
    required this.viewingAccountId,
    required this.owners,
    required this.createdAt,
    required this.updatedAt,
    this.startDate,
    this.endDate,
    this.thumbnailAssetId,
  });

  final String id;
  final String name;
  final int assetCount;

  /// When this Album was created/last changed — distinct from [startDate]/
  /// [endDate], which bracket its Assets' capture times, not the Album
  /// record itself. Both exist to support sorting by either.
  final DateTime createdAt;
  final DateTime updatedAt;

  final DateTime? startDate;
  final DateTime? endDate;

  /// The Asset whose thumbnail represents this Album in the browser, or null
  /// for an empty Album.
  final String? thumbnailAssetId;

  /// The configured Account whose key is used to read this Album for the
  /// rest of a Review Session.
  ///
  /// Any member of a shared Album can see every Asset in it regardless of who
  /// owns which, so one Account's key is enough — this is simply the first
  /// configured Account that reported seeing this Album.
  final String viewingAccountId;

  /// Every contributing Owner, owner first.
  final List<Owner> owners;

  /// Whether this Album holds an Asset from an Owner with no configured
  /// Account — the Reviewer needs to know this before spending an hour
  /// reviewing something they cannot fully clear out.
  bool get hasLockedOwner => owners.any((owner) => !owner.hasAccount);

  @override
  bool operator ==(Object other) =>
      other is Album &&
      other.id == id &&
      other.name == name &&
      other.assetCount == assetCount &&
      other.createdAt == createdAt &&
      other.updatedAt == updatedAt &&
      other.startDate == startDate &&
      other.endDate == endDate &&
      other.thumbnailAssetId == thumbnailAssetId &&
      other.viewingAccountId == viewingAccountId &&
      _listEquals(other.owners, owners);

  @override
  int get hashCode => Object.hash(
    id,
    name,
    assetCount,
    createdAt,
    updatedAt,
    startDate,
    endDate,
    thumbnailAssetId,
    viewingAccountId,
    Object.hashAll(owners),
  );

  @override
  String toString() => 'Album($name, $assetCount assets)';
}

bool _listEquals(List<Object?> a, List<Object?> b) {
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}
