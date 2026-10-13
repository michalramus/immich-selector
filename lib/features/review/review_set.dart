import '../../core/immich/immich_asset.dart';

/// One Asset in a Review Set, badged with what the Reviewer needs to tell two
/// near-identical copies apart.
class ReviewEntry {
  const ReviewEntry({
    required this.assetId,
    required this.ownerId,
    required this.viewingAccountId,
    required this.filename,
    required this.capturedAt,
    required this.mediaType,
    required this.isStacked,
    this.cameraLabel,
  });

  final String assetId;

  /// Who owns this Asset — who may delete it, once Execute exists.
  final String ownerId;

  /// The configured Account whose key can fetch this entry's media.
  ///
  /// For an Album this is constant across every entry (any member can read a
  /// shared Album); for a Timeline Query it varies per entry, since Immich
  /// search returns only the key holder's own Assets.
  final String viewingAccountId;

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
      other.viewingAccountId == viewingAccountId &&
      other.filename == filename &&
      other.capturedAt == capturedAt &&
      other.mediaType == mediaType &&
      other.cameraLabel == cameraLabel &&
      other.isStacked == isStacked;

  @override
  int get hashCode => Object.hash(
    assetId,
    ownerId,
    viewingAccountId,
    filename,
    capturedAt,
    mediaType,
    cameraLabel,
    isStacked,
  );
}

/// One culling pass's Assets, gathered from a single Source.
///
/// Always chronological by capture time, ascending or descending as the
/// Source asked for — `buildReviewSet` establishes that order once, so
/// nothing downstream re-sorts it.
class ReviewSet {
  const ReviewSet(this.entries);

  final List<ReviewEntry> entries;

  int get length => entries.length;
  bool get isEmpty => entries.isEmpty;
}
