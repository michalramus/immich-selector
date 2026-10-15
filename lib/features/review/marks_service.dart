import 'dart:async';

import '../../core/db/app_database.dart';
import 'review_set.dart';

/// One Asset's Review State (CONTEXT.md): Discard is never stored — it's
/// derived as Reviewed-without-Keep, per ADR-0003/0004.
class MarkState {
  const MarkState({this.kept = false, this.reviewed = false});

  static const unreviewed = MarkState();

  final bool kept;
  final bool reviewed;

  bool get isDiscard => reviewed && !kept;

  @override
  bool operator ==(Object other) =>
      other is MarkState && other.kept == kept && other.reviewed == reviewed;

  @override
  int get hashCode => Object.hash(kept, reviewed);
}

/// Live Keep/Discard/Unreviewed counts over one Review Set.
class ReviewCounts {
  const ReviewCounts({
    required this.kept,
    required this.discarded,
    required this.unreviewed,
  });

  final int kept;
  final int discarded;
  final int unreviewed;
}

ReviewCounts computeReviewCounts(
  ReviewSet reviewSet,
  Map<String, MarkState> marks,
) => reviewCountsFor(reviewSet.entries.map((entry) => entry.assetId), marks);

/// Same tally as [computeReviewCounts], over bare Asset ids rather than a
/// full [ReviewSet] - what the Sessions list (#9) needs for progress counts
/// without reconstructing a Review Set just to read them.
ReviewCounts reviewCountsFor(
  Iterable<String> assetIds,
  Map<String, MarkState> marks,
) {
  var kept = 0;
  var discarded = 0;
  var unreviewed = 0;
  for (final assetId in assetIds) {
    final mark = marks[assetId] ?? MarkState.unreviewed;
    if (!mark.reviewed) {
      unreviewed++;
    } else if (mark.kept) {
      kept++;
    } else {
      discarded++;
    }
  }
  return ReviewCounts(kept: kept, discarded: discarded, unreviewed: unreviewed);
}

/// Keep/Reviewed marks for every Asset, written to the local database as
/// they're made (ADR-0003), independent of any one Review Session.
///
/// Mirrors the database into [_current]: seeded from [AppDatabase.watchMarks]
/// so a fresh instance starts from whatever is already persisted (otherwise
/// a cold start would default every Asset to Unreviewed and double-Keep one
/// already Kept from a previous run), then kept ahead of it optimistically on
/// every local write. Without that second part, two `toggleKeep` calls close
/// enough together — OS key-repeat holding `space` down, for instance — could
/// both read the same not-yet-updated snapshot of `watchMarks()` (the drift
/// stream round-trips through its own isolate) and compute the same
/// "previous" state, turning a toggle-off into a no-op.
class MarksService {
  MarksService({required AppDatabase database}) : _db = database {
    _subscription = _db.watchMarks().listen((rows) {
      for (final row in rows) {
        _current[row.assetId] = MarkState(
          kept: row.kept,
          reviewed: row.reviewed,
        );
      }
    });
  }

  final AppDatabase _db;
  final Map<String, MarkState> _current = {};

  /// Each element is one logical action's full set of previous-states: length
  /// 1 for `toggleKeep`/a single-Asset bulk call, length N for a real bulk
  /// action — so one `undo()` pop always reverses one whole action, never
  /// half of it.
  final List<List<_UndoEntry>> _undo = [];
  late final StreamSubscription<List<MarkRow>> _subscription;

  Stream<Map<String, MarkState>> watchMarks() => _db.watchMarks().map(
    (rows) => {
      for (final row in rows)
        row.assetId: MarkState(kept: row.kept, reviewed: row.reviewed),
    },
  );

  bool get canUndo => _undo.isNotEmpty;

  /// The Keep/Reviewed state this service currently holds for [assetId] —
  /// reflects every write already applied here, even before its database
  /// round trip (or [marksProvider]'s own stream) has caught up. Callers that
  /// need to decide on top of the *very latest* mark — such as whether a
  /// selection is already all-Keep before toggling it again — must read this
  /// instead of the stream-backed provider, for the same reason `toggleKeep`
  /// itself reads `_current` rather than a snapshot: two decisions made close
  /// enough together must never both compute against the same stale state.
  MarkState stateOf(String assetId) =>
      _current[assetId] ?? MarkState.unreviewed;

  void dispose() => _subscription.cancel();

  /// Toggles Keep on [assetId], against this service's own tracked state —
  /// see the class doc for why that's safer than a caller-supplied snapshot.
  Future<void> toggleKeep(String assetId) async {
    final previous = _current[assetId] ?? MarkState.unreviewed;
    final next = MarkState(
      kept: !previous.kept,
      reviewed: previous.reviewed || !previous.kept,
    );
    _current[assetId] = next;
    _undo.add([_UndoEntry(assetId, previous)]);
    try {
      await _db.setKept(assetId, next.kept);
    } catch (_) {
      _current[assetId] = previous;
      _undo.removeLast();
      rethrow;
    }
  }

  /// Sets Keep across every Asset in [assetIds] as one action: `true` marks
  /// all of them Keep (and so Reviewed); `false` clears Keep but leaves
  /// Reviewed as each Asset's own, same as `toggleKeep`'s "off" branch —
  /// clearing Keep makes a Reviewed Asset a Discard, never silently
  /// Unreviewed.
  Future<void> setKeptBulk(Iterable<String> assetIds, {required bool kept}) =>
      _applyBulk(
        assetIds,
        (previous) => kept
            ? const MarkState(kept: true, reviewed: true)
            : MarkState(kept: false, reviewed: previous.reviewed),
      );

  /// Marks every Asset in [assetIds] Reviewed without touching Keep — `R`,
  /// for Assets judged Discard straight from the grid.
  Future<void> markSelectionReviewed(Iterable<String> assetIds) => _applyBulk(
    assetIds,
    (previous) => MarkState(kept: previous.kept, reviewed: true),
  );

  /// Resets every Asset in [assetIds] fully to Unreviewed, Keep included —
  /// `shift+R`, so a second look is a genuinely fresh judgement rather than
  /// one Dwell away from silently re-confirming the old Keep.
  Future<void> markSelectionUnreviewed(Iterable<String> assetIds) =>
      _applyBulk(assetIds, (_) => MarkState.unreviewed);

  /// Applies [transform] to every Asset in [assetIds] against this service's
  /// own tracked state, as one undo step and one DB transaction.
  Future<void> _applyBulk(
    Iterable<String> assetIds,
    MarkState Function(MarkState previous) transform,
  ) async {
    final previousStates = <String, MarkState>{};
    final nextStates = <String, MarkState>{};
    for (final id in assetIds) {
      final previous = _current[id] ?? MarkState.unreviewed;
      previousStates[id] = previous;
      nextStates[id] = transform(previous);
    }
    nextStates.forEach((id, next) => _current[id] = next);
    final group = [
      for (final entry in previousStates.entries)
        _UndoEntry(entry.key, entry.value),
    ];
    _undo.add(group);
    try {
      await _db.restoreMarksBulk({
        for (final entry in nextStates.entries)
          entry.key: (kept: entry.value.kept, reviewed: entry.value.reviewed),
      });
    } catch (_) {
      previousStates.forEach((id, previous) => _current[id] = previous);
      _undo.removeLast();
      rethrow;
    }
  }

  /// Earns Reviewed by Dwell (ADR-0004). Never pushed to the undo stack —
  /// it's not a mark the Reviewer made, just time passing. Errors are
  /// swallowed, same as prefetch: a missed Dwell write costs only a re-dwell
  /// later, never correctness, and this must never crash the app from a bare
  /// `Timer` callback with nothing awaiting it.
  Future<void> markReviewed(String assetId) async {
    final previous = _current[assetId] ?? MarkState.unreviewed;
    if (previous.reviewed) return;
    _current[assetId] = MarkState(kept: previous.kept, reviewed: true);
    try {
      await _db.markReviewed(assetId);
    } catch (_) {
      _current[assetId] = previous;
    }
  }

  /// Reverses the last action — [toggleKeep] or a bulk action — restoring
  /// exactly the state(s) it overwrote, as the one step it was applied in.
  /// For [toggleKeep] that includes back to fully Unreviewed, if that Keep
  /// is what earned Reviewed in the first place.
  Future<void> undo() async {
    if (_undo.isEmpty) return;
    final group = _undo.removeLast();
    final beforeUndo = {
      for (final entry in group)
        entry.assetId: _current[entry.assetId] ?? MarkState.unreviewed,
    };
    for (final entry in group) {
      _current[entry.assetId] = entry.previous;
    }
    try {
      await _db.restoreMarksBulk({
        for (final entry in group)
          entry.assetId: (
            kept: entry.previous.kept,
            reviewed: entry.previous.reviewed,
          ),
      });
    } catch (_) {
      for (final entry in group) {
        _current[entry.assetId] = beforeUndo[entry.assetId]!;
      }
      _undo.add(group);
      rethrow;
    }
  }
}

class _UndoEntry {
  const _UndoEntry(this.assetId, this.previous);
  final String assetId;
  final MarkState previous;
}
