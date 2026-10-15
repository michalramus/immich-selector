import 'immich_user.dart';

/// How many Assets one Owner contributed to an Album.
///
/// Immich only computes this for a shared Album's detail — a non-shared
/// Album has exactly one contributor, its owner, for the whole `assetCount`.
class ImmichContributorCount {
  const ImmichContributorCount({
    required this.userId,
    required this.assetCount,
  });

  factory ImmichContributorCount.fromJson(Map<String, Object?> json) =>
      ImmichContributorCount(
        userId: json['userId']! as String,
        assetCount: json['assetCount']! as int,
      );

  final String userId;
  final int assetCount;

  @override
  bool operator ==(Object other) =>
      other is ImmichContributorCount &&
      other.userId == userId &&
      other.assetCount == assetCount;

  @override
  int get hashCode => Object.hash(userId, assetCount);
}

List<ImmichUser> _membersFromJson(Object? albumUsers) =>
    (albumUsers! as List<Object?>)
        .cast<Map<String, Object?>>()
        .map(
          (entry) =>
              ImmichUser.fromJson(entry['user']! as Map<String, Object?>),
        )
        .toList();

/// An Album as `GET /albums` lists it: metadata only, no Assets.
///
/// The owner and every shared member come through regardless — only an
/// Album's member can contribute an Asset to it, so this is already enough
/// to name every possible contributor, just not yet how many each gave.
class ImmichAlbumSummary {
  const ImmichAlbumSummary({
    required this.id,
    required this.name,
    required this.assetCount,
    required this.ownerId,
    required this.shared,
    required this.members,
    required this.createdAt,
    required this.updatedAt,
    this.startDate,
    this.endDate,
    this.thumbnailAssetId,
  });

  factory ImmichAlbumSummary.fromJson(Map<String, Object?> json) {
    final startDate = json['startDate'] as String?;
    final endDate = json['endDate'] as String?;
    final members = _membersFromJson(json['albumUsers']);
    if (members.isEmpty) {
      // The schema requires at least one entry (the owner); an empty array
      // is as unusable a reply as a wrong type, so it fails the same way -
      // caught by _shaped/_shapedList's existing FormatException handling,
      // not an uncaught StateError from `.first` below.
      throw const FormatException('albumUsers must not be empty');
    }
    return ImmichAlbumSummary(
      id: json['id']! as String,
      name: json['albumName']! as String,
      assetCount: json['assetCount']! as int,
      // AlbumResponseDto carries no `owner`/`ownerId` field - the server's
      // own schema says the first `albumUsers` entry is always the owner.
      ownerId: members.first.id,
      shared: json['shared']! as bool,
      members: members,
      createdAt: DateTime.parse(json['createdAt']! as String),
      updatedAt: DateTime.parse(json['updatedAt']! as String),
      startDate: startDate == null ? null : DateTime.parse(startDate),
      endDate: endDate == null ? null : DateTime.parse(endDate),
      thumbnailAssetId: json['albumThumbnailAssetId'] as String?,
    );
  }

  final String id;
  final String name;
  final int assetCount;
  final String ownerId;

  /// Whether this Album has any member besides its owner.
  final bool shared;

  /// The owner, then every other member — Immich's own ordering.
  final List<ImmichUser> members;

  final DateTime createdAt;
  final DateTime updatedAt;
  final DateTime? startDate;
  final DateTime? endDate;

  /// The Asset whose thumbnail represents this Album in a browser, or null
  /// for an empty Album.
  final String? thumbnailAssetId;
}

/// An Album as `GET /albums/{id}` describes it: its summary plus, for a
/// shared Album, the per-Owner breakdown. Carries no Assets - that field
/// does not exist on this endpoint; see [ImmichClient.searchAlbumAssets].
class ImmichAlbumDetail {
  const ImmichAlbumDetail({required this.summary, this.contributorCounts});

  factory ImmichAlbumDetail.fromJson(Map<String, Object?> json) =>
      ImmichAlbumDetail(
        summary: ImmichAlbumSummary.fromJson(json),
        contributorCounts: (json['contributorCounts'] as List<Object?>?)
            ?.cast<Map<String, Object?>>()
            .map(ImmichContributorCount.fromJson)
            .toList(),
      );

  final ImmichAlbumSummary summary;

  /// Null unless the Album is shared — see [ImmichContributorCount].
  final List<ImmichContributorCount>? contributorCounts;

  String get id => summary.id;
  String get name => summary.name;
  int get assetCount => summary.assetCount;
  String get ownerId => summary.ownerId;
  bool get shared => summary.shared;
  List<ImmichUser> get members => summary.members;
  DateTime get createdAt => summary.createdAt;
  DateTime get updatedAt => summary.updatedAt;
  DateTime? get startDate => summary.startDate;
  DateTime? get endDate => summary.endDate;
  String? get thumbnailAssetId => summary.thumbnailAssetId;
}
