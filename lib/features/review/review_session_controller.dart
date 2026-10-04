import 'dart:async';

import 'package:riverpod_annotation/riverpod_annotation.dart';

import '../../core/cache/cache_providers.dart';
import '../../core/immich/immich_asset.dart';
import '../../core/immich/immich_client.dart';
import '../accounts/accounts_providers.dart';
import '../sources/album.dart';
import 'dwell_tracker.dart';
import 'marks_providers.dart';
import 'marks_service.dart';
import 'review_set.dart';
import 'review_set_builder.dart';

part 'review_session_controller.g.dart';

/// Which way the Reviewer was last moving through a Review Set.
///
/// Drives prefetch: only the Assets ahead in this direction are worth having
/// ready before they are actually asked for.
enum ReviewDirection { forward, backward }

/// How many Assets ahead of the current position get prefetched.
const prefetchAhead = 30;

/// How long an Asset must stay current to earn Reviewed (ADR-0004).
const dwellDuration = Duration(milliseconds: 250);

/// One Review Session's state: its Review Set, where the Reviewer is in it,
/// and the Owners it can badge Assets with.
///
/// The Owner breakdown is the one captured when the Session started;
/// re-diffing it against a changed Album is #9's job, not this one's.
class ReviewSessionState {
  const ReviewSessionState({
    required this.reviewSet,
    required this.currentIndex,
    required this.owners,
    this.lastDirection,
  });

  final ReviewSet reviewSet;
  final int currentIndex;
  final List<AlbumOwner> owners;
  final ReviewDirection? lastDirection;

  /// The Asset the Reviewer is looking at. Only valid for a non-empty Review
  /// Set — an Album with nothing to review is the caller's concern to detect.
  ReviewEntry get current => reviewSet.entries[currentIndex];

  /// The Owner badge for [ownerId], or null if genuinely unknown — should
  /// never happen for an Asset drawn from this Session's own Album.
  AlbumOwner? ownerOf(String ownerId) {
    for (final owner in owners) {
      if (owner.id == ownerId) return owner;
    }
    return null;
  }

  /// The filmstrip's visible entries: up to [radius] on each side of the
  /// current position, clamped at the Review Set's ends rather than thrown.
  List<ReviewEntry> filmstripWindow(int radius) {
    if (reviewSet.isEmpty) return const [];
    final start = (currentIndex - radius).clamp(0, reviewSet.length - 1);
    final end = (currentIndex + radius).clamp(0, reviewSet.length - 1);
    return reviewSet.entries.sublist(start, end + 1);
  }

  ReviewSessionState _moved(int newIndex, ReviewDirection direction) =>
      ReviewSessionState(
        reviewSet: reviewSet,
        currentIndex: newIndex,
        owners: owners,
        lastDirection: direction,
      );
}

/// One Review Session over one Album: assembling its Review Set and moving
/// through it with [next]/[previous].
///
/// Nothing here is persisted — a Session lives only as long as something
/// watches this provider. Session persistence and resuming are #9.
@riverpod
class ReviewSession extends _$ReviewSession {
  late ImmichClient _client;
  late String _apiKey;
  late DwellTracker _dwell;

  @override
  Future<ReviewSessionState> build(Album album) async {
    final accounts = ref.watch(accountsServiceProvider);
    final serverUrl = await accounts.serverUrl();
    final apiKey = await accounts.apiKeyFor(album.viewingAccountId);
    if (serverUrl == null || apiKey == null) {
      // SourcesService never hands out an Album without a usable viewing
      // Account, so reaching this means that invariant broke upstream.
      throw StateError(
        'Album ${album.id} has no usable viewing Account to read it with.',
      );
    }
    _apiKey = apiKey;
    _client = ref.watch(immichClientFactoryProvider)(Uri.parse(serverUrl));

    _dwell = DwellTracker(
      duration: dwellDuration,
      onDwelled: (assetId) => ref.read(marksServiceProvider).markReviewed(assetId),
    );
    ref.onDispose(_dwell.dispose);

    final assets = <ImmichAsset>[];
    String? cursor;
    do {
      final page = await _client.searchAlbumAssets(
        apiKey: _apiKey,
        albumId: album.id,
        cursor: cursor,
      );
      assets.addAll(page.assets);
      cursor = page.nextCursor;
    } while (cursor != null);

    final reviewSet = await buildReviewSet(
      assets,
      fetchStack: (stackId) => _client.stack(apiKey: _apiKey, stackId: stackId),
    );

    if (!reviewSet.isEmpty) {
      _dwell.currentChangedTo(reviewSet.entries[0].assetId);
    }

    // Best-effort: the initial screen shouldn't wait on this, and a failed
    // prefetch only costs later speed, never correctness.
    unawaited(_prefetch(reviewSet, -1, ReviewDirection.forward));

    return ReviewSessionState(
      reviewSet: reviewSet,
      currentIndex: 0,
      owners: album.owners,
    );
  }

  /// Moves to the next Asset, clamped at the Review Set's end (no
  /// wraparound). Returns once prefetch for the new position has settled —
  /// callers are never required to await this, it just lets tests observe
  /// prefetch deterministically rather than racing a fire-and-forget Future.
  Future<void> next() => _move(1, ReviewDirection.forward);

  /// Moves to the previous Asset, clamped at the Review Set's start.
  Future<void> previous() => _move(-1, ReviewDirection.backward);

  /// Toggles Keep on the current Asset.
  Future<void> toggleKeep() async {
    final current = state.value;
    if (current == null) return;
    final assetId = current.current.assetId;
    final marks = ref.read(marksProvider).value ?? const {};
    final previous = marks[assetId] ?? MarkState.unreviewed;
    await ref.read(marksServiceProvider).toggleKeep(assetId, previous);
  }

  /// Reverses the last Keep toggle, wherever in the app it happened.
  Future<void> undoLastMark() => ref.read(marksServiceProvider).undo();

  /// Moves to the first Unreviewed entry after the current position; a
  /// no-op if everything ahead is already Reviewed.
  Future<void> jumpToNextUnreviewed() {
    final current = state.value;
    if (current == null) return Future.value();
    final marks = ref.read(marksProvider).value ?? const {};
    for (var i = current.currentIndex + 1; i < current.reviewSet.length; i++) {
      final assetId = current.reviewSet.entries[i].assetId;
      if (!(marks[assetId]?.reviewed ?? false)) {
        return _goTo(i, ReviewDirection.forward);
      }
    }
    return Future.value();
  }

  Future<void> _move(int step, ReviewDirection direction) {
    final current = state.value;
    if (current == null || current.reviewSet.isEmpty) {
      return Future.value();
    }
    final newIndex = (current.currentIndex + step).clamp(
      0,
      current.reviewSet.length - 1,
    );
    return _goTo(newIndex, direction);
  }

  Future<void> _goTo(int newIndex, ReviewDirection direction) {
    final current = state.value!;
    state = AsyncData(current._moved(newIndex, direction));
    _dwell.currentChangedTo(current.reviewSet.entries[newIndex].assetId);
    return _prefetch(current.reviewSet, newIndex, direction);
  }

  /// Populates the disk cache — never any UI-facing provider state — with
  /// thumbnail and preview bytes for the next [prefetchAhead] Assets in
  /// [direction], so a held arrow key finds them already there. A failed
  /// fetch here is silently dropped: prefetch only ever buys speed later, it
  /// never changes what the Reviewer sees now.
  Future<void> _prefetch(
    ReviewSet reviewSet,
    int fromIndex,
    ReviewDirection direction,
  ) async {
    final cache = await ref.read(diskImageCacheProvider.future);
    final step = direction == ReviewDirection.forward ? 1 : -1;

    final fetches = <Future<void>>[];
    for (var i = 1; i <= prefetchAhead; i++) {
      final index = fromIndex + step * i;
      if (index < 0 || index >= reviewSet.length) break;
      final assetId = reviewSet.entries[index].assetId;
      for (final size in ThumbnailSize.values) {
        fetches.add(
          cache
              .getOrFetch(
                '$assetId.${size.name}',
                () => _client.thumbnailBytes(
                  apiKey: _apiKey,
                  assetId: assetId,
                  size: size,
                ),
              )
              .then((_) {}, onError: (_) {}),
        );
      }
    }
    await Future.wait(fetches);
  }
}
