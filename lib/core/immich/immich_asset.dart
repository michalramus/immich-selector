/// What kind of media an Asset is.
enum AssetType { image, video, audio, other }

AssetType _assetTypeFromJson(String value) => switch (value) {
  'IMAGE' => AssetType.image,
  'VIDEO' => AssetType.video,
  'AUDIO' => AssetType.audio,
  _ => AssetType.other,
};

/// The reverse of [_assetTypeFromJson] - for building a search filter that
/// restricts results to one media type, rather than reading one back.
String assetTypeToJson(AssetType type) => switch (type) {
  AssetType.image => 'IMAGE',
  AssetType.video => 'VIDEO',
  AssetType.audio => 'AUDIO',
  AssetType.other => 'OTHER',
};

/// One photo or video, as Immich describes it in an Album, search result or
/// Stack.
class ImmichAsset {
  const ImmichAsset({
    required this.id,
    required this.ownerId,
    required this.originalFileName,
    required this.fileCreatedAt,
    required this.type,
    this.cameraMake,
    this.cameraModel,
    this.livePhotoVideoId,
    this.stackId,
  });

  factory ImmichAsset.fromJson(Map<String, Object?> json) {
    final exifInfo = json['exifInfo'] as Map<String, Object?>?;
    final stack = json['stack'] as Map<String, Object?>?;
    return ImmichAsset(
      id: json['id']! as String,
      ownerId: json['ownerId']! as String,
      originalFileName: json['originalFileName']! as String,
      fileCreatedAt: DateTime.parse(json['fileCreatedAt']! as String),
      type: _assetTypeFromJson(json['type']! as String),
      cameraMake: exifInfo?['make'] as String?,
      cameraModel: exifInfo?['model'] as String?,
      livePhotoVideoId: json['livePhotoVideoId'] as String?,
      stackId: stack?['id'] as String?,
    );
  }

  final String id;

  /// The Immich user id that owns this Asset — who may delete it.
  final String ownerId;

  final String originalFileName;

  /// When this Asset was captured, the Review Set's sort key.
  final DateTime fileCreatedAt;

  final AssetType type;

  final String? cameraMake;
  final String? cameraModel;

  /// The id of this Asset's hidden motion-photo video part, if it is a live
  /// photo still. That part must never surface as its own Review Set entry.
  final String? livePhotoVideoId;

  /// The Stack this Asset is the primary of, if any.
  ///
  /// A search, timeline or Album result names only the primary; the rest of
  /// the Stack is reached through `GET /stacks/{stackId}` (ADR-0005).
  final String? stackId;

  @override
  bool operator ==(Object other) =>
      other is ImmichAsset &&
      other.id == id &&
      other.ownerId == ownerId &&
      other.originalFileName == originalFileName &&
      other.fileCreatedAt == fileCreatedAt &&
      other.type == type &&
      other.cameraMake == cameraMake &&
      other.cameraModel == cameraModel &&
      other.livePhotoVideoId == livePhotoVideoId &&
      other.stackId == stackId;

  @override
  int get hashCode => Object.hash(
    id,
    ownerId,
    originalFileName,
    fileCreatedAt,
    type,
    cameraMake,
    cameraModel,
    livePhotoVideoId,
    stackId,
  );
}
