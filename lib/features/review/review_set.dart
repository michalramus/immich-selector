import '../../core/immich/immich_asset.dart';

/// One Asset in a Review Set, badged with what the Reviewer needs to tell two
/// near-identical copies apart.
class ReviewEntry {
  const ReviewEntry({
    required this.assetId,
    required this.ownerId,
    required this.filename,
    required this.capturedAt,
    required this.mediaType,
    required this.isStacked,
    this.cameraLabel,
  });

  final String assetId;

  /// Who owns this Asset — who may delete it, once Execute exists.
  final String ownerId;

  final String filename;
  final DateTime capturedAt;
  final AssetType mediaType;

  /// Make and model, formatted for display — null if Immich reported neither.
  final String? cameraLabel;

  /// Whether this entry came from expanding a Stack (ADR-0005) — culling a
  /// burst frame by frame is the point, so this is shown, not hidden.
  final bool isStacked;

  @override
  bool operator ==(Object other) =>
      other is ReviewEntry &&
      other.assetId == assetId &&
      other.ownerId == ownerId &&
      other.filename == filename &&
      other.capturedAt == capturedAt &&
      other.mediaType == mediaType &&
      other.cameraLabel == cameraLabel &&
      other.isStacked == isStacked;

  @override
  int get hashCode => Object.hash(
    assetId,
    ownerId,
    filename,
    capturedAt,
    mediaType,
    cameraLabel,
    isStacked,
  );
}

/// One culling pass's Assets, gathered from a single Source.
///
/// Always chronological by capture time — `buildReviewSet` establishes that
/// order once, so nothing downstream re-sorts it.
class ReviewSet {
  const ReviewSet(this.entries);

  final List<ReviewEntry> entries;

  int get length => entries.length;
  bool get isEmpty => entries.isEmpty;
}
