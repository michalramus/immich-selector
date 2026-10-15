import 'dart:convert';

import '../../core/db/app_database.dart';
import '../sources/source.dart';
import 'marks_service.dart';

/// What changed since a Session was last opened - "N new, M gone" on
/// [ReviewScreen]'s resume banner (#9). Absent entirely for a brand-new
/// Session, where showing a diff against nothing would be meaningless.
class SessionDiff {
  const SessionDiff({required this.added, required this.removed});

  final int added;
  final int removed;
}

/// One open Review Session as the launch list (#9) shows it: its Source and
/// live progress, without re-fetching anything from Immich.
class SessionSummary {
  const SessionSummary({
    required this.source,
    required this.createdAt,
    required this.lastOpenedAt,
    required this.counts,
  });

  final Source source;
  final DateTime createdAt;
  final DateTime lastOpenedAt;
  final ReviewCounts counts;
}

/// Review Sessions as a real, listable, durable entity (#9) - [AppDatabase]'s
/// [ReviewSessions]/[SessionAssets] tables plus the global [Marks] they're
/// diffed against, never re-keyed by Session (ADR-0003: Keep is a property
/// of the Asset, not of one pass over it).
class SessionsService {
  SessionsService({required AppDatabase database}) : _db = database;

  final AppDatabase _db;

  /// Diffs [currentAssetIds] - a fresh fetch of [source]'s Review Set -
  /// against what this Session last saw, and records the new membership.
  /// Null on a first-ever sync (nothing to diff against); otherwise what
  /// changed, even if both counts are zero.
  Future<SessionDiff?> sync(Source source, Set<String> currentAssetIds) async {
    final result = await _db.syncSession(
      sourceKey: source.executionKey,
      sourceJson: jsonEncode(source.toJson()),
      currentAssetIds: currentAssetIds,
      now: DateTime.now(),
    );
    if (result.isNew) return null;
    return SessionDiff(added: result.added, removed: result.removed);
  }

  /// Every open Session (not yet executed), newest-opened first, with live
  /// Keep/Discard/Unreviewed counts over its current membership.
  ///
  /// Each row's work runs concurrently via [Future.wait] rather than one
  /// sequential DB round-trip at a time, and a row that fails to decode (a
  /// future field rename, a corrupted write) is dropped rather than
  /// blanking every other, healthy Session out of the list.
  Future<List<SessionSummary>> openSessions() async {
    final rows = await _db.openSessions();
    final summaries = await Future.wait(rows.map(_summaryFor));
    return [for (final summary in summaries) ?summary];
  }

  Future<SessionSummary?> _summaryFor(ReviewSessionRow row) async {
    try {
      final assetIds = await _db.sessionAssetIds(row.sourceKey);
      final markRows = await _db.marksFor(assetIds);
      final marks = {
        for (final mark in markRows)
          mark.assetId: MarkState(kept: mark.kept, reviewed: mark.reviewed),
      };
      return SessionSummary(
        source: Source.fromJson(
          jsonDecode(row.sourceJson) as Map<String, Object?>,
        ),
        createdAt: row.createdAt,
        lastOpenedAt: row.lastOpenedAt,
        counts: reviewCountsFor(assetIds, marks),
      );
    } catch (_) {
      // A field rename, an enum value `AssetType.values.byName` no longer
      // recognises, a partially-written row - whatever broke decoding this
      // one Session must not blank every other, healthy Session out of the
      // list (could as easily be a TypeError from a bad cast as an
      // Exception, so this is deliberately not narrowed to `on Exception`).
      return null;
    }
  }

  /// Abandons [source]'s Session: "a pass I regret leaves nothing behind" -
  /// drops the Session and deletes every Mark it leaves with no other open
  /// Session still referencing it (see [AppDatabase.abandonSession]).
  Future<void> abandon(Source source) =>
      _db.abandonSession(source.executionKey);
}
