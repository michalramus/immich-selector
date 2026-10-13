import '../review/marks_service.dart';
import '../review/review_set.dart';
import '../sources/album.dart';

/// One Owner's Keep/Discard/Unreviewed counts within a Review Set, plus
/// whether this app holds a key for them - the one thing that decides
/// whether their Discards can ever actually be deleted.
class OwnerPlanBreakdown {
  const OwnerPlanBreakdown({
    required this.ownerId,
    required this.displayName,
    required this.hasAccount,
    required this.kept,
    required this.discarded,
    required this.unreviewed,
  });

  final String ownerId;
  final String displayName;
  final bool hasAccount;
  final int kept;
  final int discarded;
  final int unreviewed;

  @override
  bool operator ==(Object other) =>
      other is OwnerPlanBreakdown &&
      other.ownerId == ownerId &&
      other.displayName == displayName &&
      other.hasAccount == hasAccount &&
      other.kept == kept &&
      other.discarded == discarded &&
      other.unreviewed == unreviewed;

  @override
  int get hashCode =>
      Object.hash(ownerId, displayName, hasAccount, kept, discarded, unreviewed);

  @override
  String toString() =>
      'OwnerPlanBreakdown($displayName: kept=$kept, discarded=$discarded, '
      'unreviewed=$unreviewed, hasAccount=$hasAccount)';
}

/// Execute's full picture of one Review Set: overall totals, a per-Owner
/// breakdown, and the actual grouping Execute acts on.
///
/// Discards are split into what can be deleted - grouped by Owner, for an
/// Owner this app holds a key for (ADR-0002's per-Owner fan-out) - and what
/// is Locked: excluded from every delete, listed separately with its Owner
/// named where a name is available.
class ExecutePlan {
  const ExecutePlan({
    required this.kept,
    required this.discarded,
    required this.unreviewed,
    required this.locked,
    required this.owners,
    required this.deletableByOwner,
    required this.lockedEntries,
    required this.unreviewedEntries,
  });

  final int kept;
  final int discarded;
  final int unreviewed;
  final int locked;

  /// One entry per Owner that contributed to this Review Set, sorted by
  /// display name.
  final List<OwnerPlanBreakdown> owners;

  /// Discards grouped by Owner id, for Owners this app holds a key for.
  final Map<String, List<ReviewEntry>> deletableByOwner;

  /// Discards whose Owner this app holds no key for - never sent to delete.
  final List<ReviewEntry> lockedEntries;

  /// Still-Unreviewed entries - what "treat all Unreviewed as Discard"
  /// would act on.
  final List<ReviewEntry> unreviewedEntries;

  bool get hasUnreviewed => unreviewed > 0;
}

/// Builds an [ExecutePlan] from a Review Session's [reviewSet] and current
/// [marks].
///
/// [accountIdsWithKeys] is the set of Owner/Account ids this app actually
/// holds a usable key for - the sole source of truth for "Locked", checked
/// directly rather than trusting an owners list, because a Timeline Query's
/// own owners list (built only from its included Accounts) can be missing
/// an Owner entirely when a Stack expansion pulled in a member owned by
/// someone never searched for (ADR-0005).
///
/// [ownersForDisplay] is used only for display names - an Album's
/// contributors or a Timeline Query's included-Account owners. An Owner
/// missing from it (the Stack-expansion case above) falls back to showing
/// its raw id, matching the spec's own "named... where available" hedge.
ExecutePlan buildExecutePlan({
  required ReviewSet reviewSet,
  required Map<String, MarkState> marks,
  required Set<String> accountIdsWithKeys,
  required List<Owner> ownersForDisplay,
}) {
  final displayNames = {
    for (final owner in ownersForDisplay) owner.id: owner.displayName,
  };

  var kept = 0;
  var discarded = 0;
  var unreviewed = 0;
  var locked = 0;
  final perOwner = <String, _MutableOwnerCounts>{};
  final deletableByOwner = <String, List<ReviewEntry>>{};
  final lockedEntries = <ReviewEntry>[];
  final unreviewedEntries = <ReviewEntry>[];

  for (final entry in reviewSet.entries) {
    final mark = marks[entry.assetId] ?? MarkState.unreviewed;
    final counts = perOwner.putIfAbsent(
      entry.ownerId,
      () => _MutableOwnerCounts(),
    );

    if (!mark.reviewed) {
      unreviewed++;
      counts.unreviewed++;
      unreviewedEntries.add(entry);
    } else if (mark.kept) {
      kept++;
      counts.kept++;
    } else {
      discarded++;
      counts.discarded++;
      if (accountIdsWithKeys.contains(entry.ownerId)) {
        deletableByOwner.putIfAbsent(entry.ownerId, () => []).add(entry);
      } else {
        locked++;
        lockedEntries.add(entry);
      }
    }
  }

  final owners = [
    for (final MapEntry(key: ownerId, value: counts) in perOwner.entries)
      OwnerPlanBreakdown(
        ownerId: ownerId,
        displayName: displayNames[ownerId] ?? ownerId,
        hasAccount: accountIdsWithKeys.contains(ownerId),
        kept: counts.kept,
        discarded: counts.discarded,
        unreviewed: counts.unreviewed,
      ),
  ]..sort((a, b) => a.displayName.compareTo(b.displayName));

  return ExecutePlan(
    kept: kept,
    discarded: discarded,
    unreviewed: unreviewed,
    locked: locked,
    owners: owners,
    deletableByOwner: deletableByOwner,
    lockedEntries: lockedEntries,
    unreviewedEntries: unreviewedEntries,
  );
}

class _MutableOwnerCounts {
  int kept = 0;
  int discarded = 0;
  int unreviewed = 0;
}
