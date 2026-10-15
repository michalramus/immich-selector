import '../../core/immich/immich_asset.dart';
import '../../core/immich/stack.dart';
import 'review_set.dart';

/// How many `fetchStack` calls run at once while expanding Stacks.
///
/// A heavily-Stacked Album (a year of bursts) could otherwise fire hundreds
/// of simultaneous requests at the server.
const _stackExpansionConcurrency = 8;

/// Assembles a flat list of Assets - already paged in full from Immich's
/// search endpoint, see [ImmichClient.searchAlbumAssets] - into a Review Set.
///
/// Expands every Stack via [fetchStack] so each member becomes its own entry
/// (ADR-0005), drops every hidden live-photo motion part wherever it turns
/// up — top-level or inside a Stack — and orders the result chronologically
/// by capture time, oldest first unless [descending] asks for newest first.
/// One global sort, Stack members included — nothing is special-cased, so a
/// reversed Review Set never shows a Stack's members out of step with the
/// direction everything else reversed in.
Future<ReviewSet> buildReviewSet(
  List<ImmichAsset> assets, {
  required Future<ImmichStack> Function(ImmichAsset asset) fetchStack,
  required String Function(ImmichAsset asset) viewingAccountId,
  bool descending = false,
}) async {
  final entries = <ReviewEntry>[];
  final livePhotoVideoIds = <String>{};

  void collect(ImmichAsset asset, {required bool isStacked}) {
    if (asset.livePhotoVideoId != null) {
      livePhotoVideoIds.add(asset.livePhotoVideoId!);
    }
    entries.add(
      _toEntry(
        asset,
        isStacked: isStacked,
        viewingAccountId: viewingAccountId(asset),
      ),
    );
  }

  final stacked = assets.where((asset) => asset.stackId != null).toList();
  final unstacked = assets.where((asset) => asset.stackId == null);

  for (final asset in unstacked) {
    collect(asset, isStacked: false);
  }

  for (var i = 0; i < stacked.length; i += _stackExpansionConcurrency) {
    final batch = stacked.skip(i).take(_stackExpansionConcurrency);
    final stacks = await Future.wait(batch.map(fetchStack));
    for (final stack in stacks) {
      for (final member in stack.assets) {
        collect(member, isStacked: true);
      }
    }
  }

  final reviewable =
      entries
          .where((entry) => !livePhotoVideoIds.contains(entry.assetId))
          .toList()
        ..sort(
          (a, b) => descending
              ? b.capturedAt.compareTo(a.capturedAt)
              : a.capturedAt.compareTo(b.capturedAt),
        );

  return ReviewSet(reviewable);
}

ReviewEntry _toEntry(
  ImmichAsset asset, {
  required bool isStacked,
  required String viewingAccountId,
}) => ReviewEntry(
  assetId: asset.id,
  ownerId: asset.ownerId,
  viewingAccountId: viewingAccountId,
  filename: asset.originalFileName,
  capturedAt: asset.fileCreatedAt,
  mediaType: asset.type,
  isStacked: isStacked,
  cameraLabel: _cameraLabel(asset),
);

String? _cameraLabel(ImmichAsset asset) {
  final parts = [
    asset.cameraMake,
    asset.cameraModel,
  ].whereType<String>().where((part) => part.trim().isNotEmpty);
  final label = parts.join(' ').trim();
  return label.isEmpty ? null : label;
}
