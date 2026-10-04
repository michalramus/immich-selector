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
  const ReviewCounts({required this.kept, required this.discarded, required this.unreviewed});

  final int kept;
  final int discarded;
  final int unreviewed;
}

ReviewCounts computeReviewCounts(ReviewSet reviewSet, Map<String, MarkState> marks) {
  var kept = 0;
  var discarded = 0;
  var unreviewed = 0;
  for (final entry in reviewSet.entries) {
    final mark = marks[entry.assetId] ?? MarkState.unreviewed;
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
class MarksService {
  MarksService({required AppDatabase database}) : _db = database;

  final AppDatabase _db;
  final List<_UndoEntry> _undo = [];

  Stream<Map<String, MarkState>> watchMarks() => _db.watchMarks().map(
    (rows) => {for (final row in rows) row.assetId: MarkState(kept: row.kept, reviewed: row.reviewed)},
  );

  bool get canUndo => _undo.isNotEmpty;

  /// Toggles Keep on [assetId]. [previous] is the caller's already-known
  /// current state (from the live marks map) — this never reads the database
  /// first, so it can't race with another write the way a read-then-write
  /// would.
  Future<void> toggleKeep(String assetId, MarkState previous) async {
    _undo.add(_UndoEntry(assetId, previous));
    await _db.setKept(assetId, !previous.kept);
  }

  /// Earns Reviewed by Dwell (ADR-0004). Never pushed to the undo stack —
  /// it's not a mark the Reviewer made, just time passing.
  Future<void> markReviewed(String assetId) => _db.markReviewed(assetId);

  /// Reverses the last [toggleKeep], restoring exactly the state it
  /// overwrote — including back to fully Unreviewed, if that Keep is what
  /// earned Reviewed in the first place.
  Future<void> undo() async {
    if (_undo.isEmpty) return;
    final entry = _undo.removeLast();
    await _db.restoreMark(entry.assetId, kept: entry.previous.kept, reviewed: entry.previous.reviewed);
  }
}

class _UndoEntry {
  const _UndoEntry(this.assetId, this.previous);
  final String assetId;
  final MarkState previous;
}
