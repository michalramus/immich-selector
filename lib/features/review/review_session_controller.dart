import 'dart:async';

import 'package:riverpod_annotation/riverpod_annotation.dart';

import '../../core/cache/cache_providers.dart';
import '../../core/immich/immich_asset.dart';
import '../../core/immich/immich_client.dart';
import '../../core/immich/search.dart';
import '../../core/immich/stack.dart';
import '../accounts/accounts_providers.dart';
import '../sources/album.dart';
import '../sources/source.dart';
import 'dwell_tracker.dart';
import 'marks_providers.dart';
import 'marks_service.dart';
import 'review_set.dart';
import 'review_set_builder.dart';
import 'sessions_providers.dart';
import 'sessions_service.dart';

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
  ReviewSessionState({
    required this.reviewSet,
    required this.currentIndex,
    required this.owners,
    this.lastDirection,
    this.diff,
    Set<int>? selectedIndices,
    int? anchorIndex,
  }) : selectedIndices = selectedIndices ?? {currentIndex},
       anchorIndex = anchorIndex ?? currentIndex;

  final ReviewSet reviewSet;
  final int currentIndex;
  final List<Owner> owners;
  final ReviewDirection? lastDirection;

  /// What changed since this Session was last opened (#9) - null for a
  /// brand-new Session, where there's nothing to diff against. Fixed for the
  /// lifetime of this provider instance; it describes what happened between
  /// the previous close and this open, not a live count that moves as the
  /// Reviewer marks things now.
  final SessionDiff? diff;

  /// The Assets selected together with the current position (#5) — shared by
  /// the viewer and the grid, so switching between them never loses it.
  /// Never actually empty for a non-empty Review Set: every state-producing
  /// path below seeds it with at least [currentIndex].
  final Set<int> selectedIndices;

  /// Where a `shift`+arrow range extends from — the position a plain move,
  /// click or selectAll last anchored the selection at.
  final int anchorIndex;

  /// The Asset the Reviewer is looking at. Only valid for a non-empty Review
  /// Set — an Album with nothing to review is the caller's concern to detect.
  ReviewEntry get current => reviewSet.entries[currentIndex];

  /// The Asset ids under [selectedIndices], in no particular order.
  Set<String> get selectedAssetIds => {
    for (final i in selectedIndices) reviewSet.entries[i].assetId,
  };

  /// The Owner badge for [ownerId], or null if genuinely unknown — should
  /// never happen for an Asset drawn from this Session's own Album.
  Owner? ownerOf(String ownerId) {
    for (final owner in owners) {
      if (owner.id == ownerId) return owner;
    }
    return null;
  }

  /// A plain move: collapses the selection to just the new position, same as
  /// clicking a single Asset.
  ReviewSessionState _moved(int newIndex, ReviewDirection direction) =>
      ReviewSessionState(
        reviewSet: reviewSet,
        currentIndex: newIndex,
        owners: owners,
        lastDirection: direction,
        diff: diff,
        selectedIndices: {newIndex},
        anchorIndex: newIndex,
      );

  /// A `shift`+arrow extension: moves the current position to [newIndex] but
  /// keeps [anchorIndex] fixed, selecting the inclusive range between them.
  ReviewSessionState _extended(int newIndex, ReviewDirection direction) {
    final lower = anchorIndex < newIndex ? anchorIndex : newIndex;
    final upper = anchorIndex < newIndex ? newIndex : anchorIndex;
    return ReviewSessionState(
      reviewSet: reviewSet,
      currentIndex: newIndex,
      owners: owners,
      lastDirection: direction,
      diff: diff,
      selectedIndices: {for (var i = lower; i <= upper; i++) i},
      anchorIndex: anchorIndex,
    );
  }

  /// A cmd+click: toggles [index] in or out of the selection and re-anchors
  /// there, without touching any other selected index. Never actually
  /// empties the selection — deselecting the sole remaining index leaves it
  /// selected, preserving the "never empty" invariant above.
  ReviewSessionState _toggled(int index, ReviewDirection direction) {
    final next = {...selectedIndices};
    final wasSelected = next.remove(index);
    if (!wasSelected) {
      next.add(index);
    } else if (next.isEmpty) {
      next.add(index);
    }

    // currentIndex must stay inside selectedIndices — toggleKeepOnSelection's
    // single-item fast path assumes the lone selected index IS current, so
    // deselecting whatever was current needs to fall back onto another
    // still-selected index rather than linger on one that no longer is.
    int newCurrent;
    if (!wasSelected) {
      newCurrent = index;
    } else if (currentIndex != index) {
      newCurrent = currentIndex;
    } else if (next.contains(currentIndex)) {
      newCurrent = currentIndex;
    } else {
      newCurrent = next.first;
    }

    return ReviewSessionState(
      reviewSet: reviewSet,
      currentIndex: newCurrent,
      owners: owners,
      lastDirection: direction,
      diff: diff,
      selectedIndices: next,
      anchorIndex: index,
    );
  }

  /// cmd+A: selects the whole Review Set without moving the current position.
  ReviewSessionState _selectedAll() => ReviewSessionState(
    reviewSet: reviewSet,
    currentIndex: currentIndex,
    owners: owners,
    lastDirection: lastDirection,
    diff: diff,
    selectedIndices: {for (var i = 0; i < reviewSet.length; i++) i},
    anchorIndex: anchorIndex,
  );

  /// A rubber-band commit: replaces the selection outright and moves the
  /// current position (and anchor) to wherever the drag was released.
  ReviewSessionState _replacedSelection(
    Set<int> indices,
    int current,
    ReviewDirection direction,
  ) => ReviewSessionState(
    reviewSet: reviewSet,
    currentIndex: current,
    owners: owners,
    lastDirection: direction,
    diff: diff,
    selectedIndices: indices,
    anchorIndex: current,
  );
}

/// One Review Session over one Source: assembling its Review Set and moving
/// through it with [next]/[previous].
///
/// Nothing here is persisted — a Session lives only as long as something
/// watches this provider. Session persistence and resuming are #9.
@riverpod
class ReviewSession extends _$ReviewSession {
  late ImmichClient _client;

  /// Which Account's key fetches media for which Account id. For an Album
  /// this holds exactly one entry (its viewing Account); for a Timeline
  /// Query, one per included Account — each Asset a search returns is that
  /// Account's own, so [ReviewEntry.viewingAccountId] always resolves here.
  late Map<String, String> _apiKeyByAccountId;

  late DwellTracker _dwell;

  @override
  Future<ReviewSessionState> build(Source source) async {
    final accounts = ref.watch(accountsServiceProvider);
    final serverUrl = await accounts.serverUrl();
    if (serverUrl == null) {
      throw StateError('No server configured to read "${source.title}" from.');
    }
    _client = ref.watch(immichClientFactoryProvider)(Uri.parse(serverUrl));

    // Every configured Account's key, not just the ones a Source actually
    // searches with: a Stack can hold a member owned by an Account that's
    // configured in this app but wasn't included in a Timeline Query, and
    // fetching that member still needs its own Account's key, same as any
    // other Asset only its Owner can read.
    final allKnownAccounts = await accounts.accounts();
    final apiKeyByAccountId = <String, String>{};
    for (final account in allKnownAccounts) {
      final apiKey = await accounts.apiKeyFor(account.id);
      if (apiKey != null) apiKeyByAccountId[account.id] = apiKey;
    }
    _apiKeyByAccountId = apiKeyByAccountId;

    String apiKeyFor(String accountId) {
      final apiKey = _apiKeyByAccountId[accountId];
      if (apiKey == null) {
        // Every Asset a Review Set ever shows is sourced from either an
        // Album's viewing Account (which can see the whole shared Album
        // regardless of who uploaded what) or a Timeline Query search run
        // under its own Owner's key — both cases name an Account this app
        // holds a key for, so reaching this means that invariant broke
        // upstream.
        throw StateError(
          'Account $accountId has no usable key to read "${source.title}" with.',
        );
      }
      return apiKey;
    }

    final List<ImmichAsset> assets;
    final List<Owner> owners;
    final String Function(ImmichAsset asset) viewingAccountIdFor;
    final Future<ImmichStack> Function(ImmichAsset asset) fetchStackFor;
    bool descending = false;

    switch (source) {
      case AlbumSource(album: final album):
        final apiKey = apiKeyByAccountId[album.viewingAccountId];
        if (apiKey == null) {
          // SourcesService never hands out an Album without a usable viewing
          // Account, so reaching this means that invariant broke upstream.
          throw StateError(
            'Album ${album.id} has no usable viewing Account to read it with.',
          );
        }

        final (collected, _) = await _fetchAll(
          accounts: [(album.viewingAccountId, apiKey)],
          fetchPage: (apiKey, cursor) => _client.searchAlbumAssets(
            apiKey: apiKey,
            albumId: album.id,
            cursor: cursor,
          ),
        );

        assets = collected;
        owners = album.owners;
        viewingAccountIdFor = (_) => album.viewingAccountId;
        fetchStackFor = (asset) => _client.stack(
          apiKey: apiKeyFor(album.viewingAccountId),
          stackId: asset.stackId!,
        );

      case TimelineQuerySource(query: final query):
        final knownAccounts = {
          for (final account in allKnownAccounts) account.id: account,
        };

        final includedAccounts = [
          for (final accountId in query.accountIds)
            if (apiKeyByAccountId[accountId] case final apiKey?)
              (accountId, apiKey),
        ];
        if (query.accountIds.isNotEmpty && includedAccounts.isEmpty) {
          throw StateError(
            'None of "${source.title}"\'s included Accounts has a usable key.',
          );
        }

        final filter = query.toFilter();
        final (collected, counts) = await _fetchAll(
          accounts: includedAccounts,
          fetchPage: (apiKey, cursor) =>
              _client.searchAssets(apiKey: apiKey, filter: filter, cursor: cursor),
        );

        assets = collected;
        owners = [
          for (final MapEntry(key: accountId, value: count) in counts.entries)
            Owner(
              id: accountId,
              displayName: knownAccounts[accountId]?.displayName ?? accountId,
              assetCount: count,
              hasAccount: true,
            ),
        ];
        // Every Asset a given Account's search returns is that Account's
        // own — Immich search never returns anyone else's — so the owner id
        // already names the right key to fetch it with.
        viewingAccountIdFor = (asset) => asset.ownerId;
        fetchStackFor = (asset) =>
            _client.stack(apiKey: apiKeyFor(asset.ownerId), stackId: asset.stackId!);
        descending = query.sortDescending;
    }

    _dwell = DwellTracker(
      duration: dwellDuration,
      onDwelled: (assetId) =>
          ref.read(marksServiceProvider).markReviewed(assetId),
    );
    ref.onDispose(_dwell.dispose);

    final reviewSet = await buildReviewSet(
      assets,
      fetchStack: fetchStackFor,
      viewingAccountId: viewingAccountIdFor,
      descending: descending,
    );

    // Diffs this fresh fetch against what the Session last saw (#9) - null
    // on a first-ever open, since there's nothing yet to diff against.
    final currentAssetIds = {
      for (final entry in reviewSet.entries) entry.assetId,
    };
    final diff = await ref
        .read(sessionsServiceProvider)
        .sync(source, currentAssetIds);

    // Resuming lands on the first thing still worth looking at, not back at
    // the start - otherwise "resume" would only carry marks forward while
    // making the Reviewer re-scroll past work already done. A no-op for a
    // fresh Session, where index 0 already is the first Unreviewed entry.
    final startIndex = _firstUnreviewedIndex(
      reviewSet,
      ref.read(marksServiceProvider),
    );

    if (!reviewSet.isEmpty) {
      _dwell.currentChangedTo(reviewSet.entries[startIndex].assetId);
    }

    // Best-effort: the initial screen shouldn't wait on this, and a failed
    // prefetch only costs later speed, never correctness.
    unawaited(_prefetch(reviewSet, startIndex - 1, ReviewDirection.forward));

    return ReviewSessionState(
      reviewSet: reviewSet,
      currentIndex: startIndex,
      owners: owners,
      diff: diff,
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
    await ref.read(marksServiceProvider).toggleKeep(current.current.assetId);
  }

  /// `shift`+→: extends the selection one Asset forward from the anchor.
  Future<void> extendSelectionNext() =>
      _extendSelection(1, ReviewDirection.forward);

  /// `shift`+←: extends the selection one Asset backward from the anchor.
  Future<void> extendSelectionPrevious() =>
      _extendSelection(-1, ReviewDirection.backward);

  /// shift+click: extends the selection from the anchor through to [index]
  /// in one jump — the mouse equivalent of [extendSelectionNext]/
  /// [extendSelectionPrevious], for an arbitrary target rather than one step.
  Future<void> extendSelectionTo(int index) {
    final current = state.value;
    if (current == null || current.reviewSet.isEmpty) return Future.value();
    final direction = index >= current.currentIndex
        ? ReviewDirection.forward
        : ReviewDirection.backward;
    return _apply(index, direction, (c, i, d) => c._extended(i, d));
  }

  /// cmd+click: adds [index] to the selection, or removes it if already
  /// selected, without touching any other selected index.
  Future<void> toggleIndexSelection(int index) {
    final current = state.value;
    if (current == null || current.reviewSet.isEmpty) return Future.value();
    final direction = index >= current.currentIndex
        ? ReviewDirection.forward
        : ReviewDirection.backward;
    return _apply(index, direction, (c, i, d) => c._toggled(i, d));
  }

  /// cmd+A: selects the whole Review Set without moving the current
  /// position.
  void selectAll() {
    final current = state.value;
    if (current == null) return;
    state = AsyncData(current._selectedAll());
  }

  /// Commits a rubber-band drag: replaces the selection with [indices] and
  /// moves the current position to wherever the drag was released.
  Future<void> replaceSelection(Set<int> indices, {required int current}) {
    final currentState = state.value;
    if (currentState == null || currentState.reviewSet.isEmpty) {
      return Future.value();
    }
    final direction = current >= currentState.currentIndex
        ? ReviewDirection.forward
        : ReviewDirection.backward;
    return _apply(
      current,
      direction,
      (c, i, d) => c._replacedSelection(indices, i, d),
    );
  }

  /// `space`: marks every selected Asset Keep, or — if every one of them is
  /// already Keep — clears Keep on all of them. A selection of one Asset
  /// (the common case, from the viewer) falls through to [toggleKeep]
  /// unchanged, rather than paying for a bulk undo step of size one.
  Future<void> toggleKeepOnSelection() async {
    final current = state.value;
    if (current == null || current.reviewSet.isEmpty) return;
    if (current.selectedIndices.length <= 1) return toggleKeep();
    final marksService = ref.read(marksServiceProvider);
    final ids = current.selectedAssetIds;
    final allKept = ids.every((id) => marksService.stateOf(id).kept);
    await marksService.setKeptBulk(ids, kept: !allKept);
  }

  /// `R`: marks every selected Asset Reviewed, leaving Keep untouched — so an
  /// Asset judged Discard from the grid stops blocking Execute.
  Future<void> markSelectionReviewed() async {
    final current = state.value;
    if (current == null || current.reviewSet.isEmpty) return;
    await ref
        .read(marksServiceProvider)
        .markSelectionReviewed(current.selectedAssetIds);
  }

  /// `shift+R`: resets every selected Asset fully to Unreviewed, Keep
  /// included, sending it back for a genuinely fresh second look.
  Future<void> markSelectionUnreviewed() async {
    final current = state.value;
    if (current == null || current.reviewSet.isEmpty) return;
    await ref
        .read(marksServiceProvider)
        .markSelectionUnreviewed(current.selectedAssetIds);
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

  Future<void> _extendSelection(int step, ReviewDirection direction) {
    final current = state.value;
    if (current == null || current.reviewSet.isEmpty) {
      return Future.value();
    }
    final newIndex = (current.currentIndex + step).clamp(
      0,
      current.reviewSet.length - 1,
    );
    return _apply(newIndex, direction, (c, i, d) => c._extended(i, d));
  }

  Future<void> _goTo(int newIndex, ReviewDirection direction) =>
      _apply(newIndex, direction, (c, i, d) => c._moved(i, d));

  Future<void> _apply(
    int newIndex,
    ReviewDirection direction,
    ReviewSessionState Function(
      ReviewSessionState current,
      int newIndex,
      ReviewDirection direction,
    )
    transition,
  ) {
    final current = state.value!;
    state = AsyncData(transition(current, newIndex, direction));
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
      final entry = reviewSet.entries[index];
      final apiKey = _apiKeyByAccountId[entry.viewingAccountId]!;
      for (final size in ThumbnailSize.values) {
        fetches.add(
          cache
              .getOrFetch(
                '${entry.assetId}.${size.name}',
                () => _client.thumbnailBytes(
                  apiKey: apiKey,
                  assetId: entry.assetId,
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

/// Pages every `(accountId, apiKey)` pair in [accounts] to exhaustion via
/// [fetchPage] — concurrently, since one Account's pages never depend on
/// another's — and returns every Asset collected plus each Account's own
/// collected count. Shared by the Album branch (a single-entry list) and
/// the Timeline Query branch (one entry per included Account) of
/// [ReviewSession.build], which otherwise differed only in which search
/// method they called.
///
/// The count is how many Assets were actually gathered for that Account,
/// not a `total` field off the search response — `SearchAssetResponseDto
/// .total` is deprecated, and a real count can never drift from what the
/// Review Set actually contains the way a server-reported snapshot could.
Future<(List<ImmichAsset>, Map<String, int>)> _fetchAll({
  required List<(String accountId, String apiKey)> accounts,
  required Future<ImmichSearchPage> Function(String apiKey, String? cursor)
  fetchPage,
}) async {
  final perAccount = await Future.wait(
    accounts.map((entry) async {
      final (accountId, apiKey) = entry;
      final collected = <ImmichAsset>[];
      String? cursor;
      do {
        final page = await fetchPage(apiKey, cursor);
        collected.addAll(page.assets);
        cursor = page.nextCursor;
      } while (cursor != null);
      return (accountId, collected);
    }),
  );

  final assets = <ImmichAsset>[];
  final counts = <String, int>{};
  for (final (accountId, collected) in perAccount) {
    assets.addAll(collected);
    counts[accountId] = collected.length;
  }
  return (assets, counts);
}

/// The index of [reviewSet]'s first Unreviewed entry, or `0` if the Review
/// Set is empty or every entry is already Reviewed - where a resumed Session
/// (or a fresh one, trivially) actually lands (#9).
int _firstUnreviewedIndex(ReviewSet reviewSet, MarksService marksService) {
  for (var i = 0; i < reviewSet.length; i++) {
    if (!marksService.stateOf(reviewSet.entries[i].assetId).reviewed) return i;
  }
  return 0;
}
