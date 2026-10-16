import 'dart:convert';

import '../../core/date_format.dart';
import '../../core/immich/immich_asset.dart';
import '../../core/immich/search.dart';

const _monthNames = [
  'January',
  'February',
  'March',
  'April',
  'May',
  'June',
  'July',
  'August',
  'September',
  'October',
  'November',
  'December',
];

/// Unit a minimum-file-size filter is entered in, before conversion to the
/// bytes [TimelineQuery.minFileSizeBytes] actually stores.
enum SizeUnit { mb, gb }

/// Parses [text] as a minimum file size in [unit] - null if [text] is empty,
/// unparsable, or non-positive, the same "no minimum" case
/// [TimelineQuery.minFileSizeBytes] treats as absent.
int? parseFileSizeBytes(String text, SizeUnit unit) {
  final value = num.tryParse(text.trim());
  if (value == null || value <= 0) return null;
  final bytesPerUnit = unit == SizeUnit.mb ? 1024 * 1024 : 1024 * 1024 * 1024;
  return (value * bytesPerUnit).round();
}

/// A Timeline Query, the second Source: a filter over every included
/// Account's Assets, gathered and merged into one chronological stream
/// (CONTEXT.md).
///
/// `takenAtFrom`/`takenAtTo` are the actual bounds a Review Session searches
/// with; [year]/[month] are convenience constructors that compute them -
/// there is no separate "mode" stored, so a Review Session never needs to
/// know how the bounds were chosen.
class TimelineQuery {
  const TimelineQuery({
    required this.accountIds,
    this.takenAtFrom,
    this.takenAtTo,
    this.inAnyAlbum,
    this.mediaType,
    this.includeArchived = false,
    this.unratedOnly = false,
    this.hasPeople,
    this.minFileSizeBytes,
    this.favorite,
    this.sortDescending = false,
  });

  factory TimelineQuery.fromJson(Map<String, Object?> json) => TimelineQuery(
    accountIds: (json['accountIds']! as List<Object?>).cast<String>(),
    takenAtFrom: _parseNullableDate(json['takenAtFrom']),
    takenAtTo: _parseNullableDate(json['takenAtTo']),
    inAnyAlbum: json['inAnyAlbum'] as bool?,
    mediaType: json['mediaType'] == null
        ? null
        : AssetType.values.byName(json['mediaType']! as String),
    includeArchived: json['includeArchived']! as bool,
    unratedOnly: json['unratedOnly']! as bool,
    hasPeople: json['hasPeople'] as bool?,
    minFileSizeBytes: json['minFileSizeBytes'] as int?,
    favorite: json['favorite'] as bool?,
    sortDescending: json['sortDescending']! as bool,
  );

  /// Everything from [year] - [takenAtTo] is the exclusive start of the next
  /// year, not Dec 31, so a plain capture-time comparison never misses the
  /// last moment of the year.
  factory TimelineQuery.year(
    int year, {
    required List<String> accountIds,
    bool? inAnyAlbum,
    AssetType? mediaType,
    bool includeArchived = false,
    bool unratedOnly = false,
    bool? hasPeople,
    int? minFileSizeBytes,
    bool? favorite,
    bool sortDescending = false,
  }) => TimelineQuery(
    accountIds: accountIds,
    takenAtFrom: DateTime(year),
    takenAtTo: DateTime(year + 1),
    inAnyAlbum: inAnyAlbum,
    mediaType: mediaType,
    includeArchived: includeArchived,
    unratedOnly: unratedOnly,
    hasPeople: hasPeople,
    minFileSizeBytes: minFileSizeBytes,
    favorite: favorite,
    sortDescending: sortDescending,
  );

  /// Everything from [year]/[month] - [takenAtTo] is the exclusive first day
  /// of the following month, rolling over into January of [year] + 1 for
  /// December.
  factory TimelineQuery.month(
    int year,
    int month, {
    required List<String> accountIds,
    bool? inAnyAlbum,
    AssetType? mediaType,
    bool includeArchived = false,
    bool unratedOnly = false,
    bool? hasPeople,
    int? minFileSizeBytes,
    bool? favorite,
    bool sortDescending = false,
  }) => TimelineQuery(
    accountIds: accountIds,
    takenAtFrom: DateTime(year, month),
    // DateTime(year, 13) rolls over to January of year + 1 on its own.
    takenAtTo: DateTime(year, month + 1),
    inAnyAlbum: inAnyAlbum,
    mediaType: mediaType,
    includeArchived: includeArchived,
    unratedOnly: unratedOnly,
    hasPeople: hasPeople,
    minFileSizeBytes: minFileSizeBytes,
    favorite: favorite,
    sortDescending: sortDescending,
  );

  /// Everything from [start] to [end] inclusive - [takenAtTo] is the
  /// exclusive day after [end], so a Reviewer picking a range that ends on a
  /// given day still gets every Asset taken on that day, not just up to its
  /// midnight.
  factory TimelineQuery.range(
    DateTime start,
    DateTime end, {
    required List<String> accountIds,
    bool? inAnyAlbum,
    AssetType? mediaType,
    bool includeArchived = false,
    bool unratedOnly = false,
    bool? hasPeople,
    int? minFileSizeBytes,
    bool? favorite,
    bool sortDescending = false,
  }) => TimelineQuery(
    accountIds: accountIds,
    takenAtFrom: start,
    takenAtTo: DateTime(end.year, end.month, end.day + 1),
    inAnyAlbum: inAnyAlbum,
    mediaType: mediaType,
    includeArchived: includeArchived,
    unratedOnly: unratedOnly,
    hasPeople: hasPeople,
    minFileSizeBytes: minFileSizeBytes,
    favorite: favorite,
    sortDescending: sortDescending,
  );

  /// Inclusive lower bound on capture time; null means open-ended.
  final DateTime? takenAtFrom;

  /// Exclusive upper bound on capture time; null means open-ended.
  final DateTime? takenAtTo;

  /// Tri-state: null means any, true/false restricts to Assets in at least
  /// one Album / in none.
  final bool? inAnyAlbum;

  /// Restricts to one media type; null means any.
  final AssetType? mediaType;

  /// Whether Archived Assets are included. Off by default (CONTEXT.md).
  final bool includeArchived;

  /// Restricts to Assets with no rating at all.
  final bool unratedOnly;

  /// Tri-state: null means any, true/false restricts to Assets with/without
  /// a recognised person.
  final bool? hasPeople;

  /// Restricts to Assets at least this many bytes, if set.
  final int? minFileSizeBytes;

  /// Tri-state: null means any, true/false restricts to favourite/
  /// non-favourite Assets.
  final bool? favorite;

  /// Which configured Accounts this query covers - one search per Account,
  /// merged client-side (CONTEXT.md).
  final List<String> accountIds;

  /// Newest-first instead of the default oldest-first. Purely how the
  /// merged Review Set is ordered - not part of [toFilter], since it
  /// changes nothing about what Immich is asked to match.
  final bool sortDescending;

  /// Every field this query asks Immich's search for, [accountIds] and
  /// [sortDescending] aside - those drive *which* searches run and *how the
  /// result is ordered*, not what each search itself asks for.
  ImmichAssetFilter toFilter() => ImmichAssetFilter(
    takenAtFrom: takenAtFrom,
    takenAtTo: takenAtTo,
    inAnyAlbum: inAnyAlbum,
    mediaType: mediaType,
    includeArchived: includeArchived,
    unratedOnly: unratedOnly,
    hasPeople: hasPeople,
    minFileSizeBytes: minFileSizeBytes,
    favorite: favorite,
  );

  /// A stable identity for this query, for the "already executed" guard
  /// (ADR-0008) - every field that contributes to [==]/[hashCode] is
  /// included, with [accountIds] sorted so account order never changes the
  /// key, matching [_sameAccounts]'s order-independence. [sortDescending]
  /// is deliberately excluded, same reason [toFilter] excludes it: it
  /// changes nothing about which Assets are actually matched.
  String get executionKey => jsonEncode({
    'takenAtFrom': takenAtFrom?.toIso8601String(),
    'takenAtTo': takenAtTo?.toIso8601String(),
    'inAnyAlbum': inAnyAlbum,
    'mediaType': mediaType?.name,
    'includeArchived': includeArchived,
    'unratedOnly': unratedOnly,
    'hasPeople': hasPeople,
    'minFileSizeBytes': minFileSizeBytes,
    'favorite': favorite,
    'accountIds': [...accountIds]..sort(),
  });

  /// This query's full definition, for persisting a Review Session's Source
  /// (#9) - unlike [executionKey] this keeps [sortDescending] and
  /// [accountIds]' original order, since it has to reconstruct an equal
  /// [TimelineQuery] via [fromJson], not just identify one.
  Map<String, Object?> toJson() => {
    'takenAtFrom': takenAtFrom?.toIso8601String(),
    'takenAtTo': takenAtTo?.toIso8601String(),
    'inAnyAlbum': inAnyAlbum,
    'mediaType': mediaType?.name,
    'includeArchived': includeArchived,
    'unratedOnly': unratedOnly,
    'hasPeople': hasPeople,
    'minFileSizeBytes': minFileSizeBytes,
    'favorite': favorite,
    'sortDescending': sortDescending,
    'accountIds': accountIds,
  };

  /// A human-readable label for the Review Set's screen title.
  ///
  /// Recognises the clean year/month shapes [TimelineQuery.year]/
  /// [TimelineQuery.month] produce; anything else with bounds falls back to
  /// the same "from"/"until"/range phrasing the Album browser already uses
  /// for a date range, so the two Sources read consistently.
  String get title {
    final from = takenAtFrom;
    final to = takenAtTo;

    if (from != null && to != null) {
      if (_isStartOfYear(from) && to == DateTime(from.year + 1)) {
        return '${from.year}';
      }
      if (_isStartOfMonth(from) && to == _nextMonth(from)) {
        return '${_monthNames[from.month - 1]} ${from.year}';
      }
    }

    if (from == null && to == null) return 'Timeline Query';
    if (from == null) {
      return 'until ${formatDate(to!.subtract(const Duration(days: 1)))}';
    }
    if (to == null) return 'from ${formatDate(from)}';
    return '${formatDate(from)} – ${formatDate(to.subtract(const Duration(days: 1)))}';
  }

  bool _isStartOfYear(DateTime date) =>
      date.month == 1 && date.day == 1 && _isMidnight(date);

  bool _isStartOfMonth(DateTime date) => date.day == 1 && _isMidnight(date);

  bool _isMidnight(DateTime date) =>
      date.hour == 0 &&
      date.minute == 0 &&
      date.second == 0 &&
      date.millisecond == 0 &&
      date.microsecond == 0;

  DateTime _nextMonth(DateTime date) => DateTime(date.year, date.month + 1);

  @override
  bool operator ==(Object other) =>
      other is TimelineQuery &&
      other.takenAtFrom == takenAtFrom &&
      other.takenAtTo == takenAtTo &&
      other.inAnyAlbum == inAnyAlbum &&
      other.mediaType == mediaType &&
      other.includeArchived == includeArchived &&
      other.unratedOnly == unratedOnly &&
      other.hasPeople == hasPeople &&
      other.minFileSizeBytes == minFileSizeBytes &&
      other.favorite == favorite &&
      other.sortDescending == sortDescending &&
      _sameAccounts(other.accountIds, accountIds);

  @override
  int get hashCode => Object.hash(
    takenAtFrom,
    takenAtTo,
    inAnyAlbum,
    mediaType,
    includeArchived,
    unratedOnly,
    hasPeople,
    minFileSizeBytes,
    favorite,
    sortDescending,
    Object.hashAllUnordered(accountIds),
  );

  @override
  String toString() => 'TimelineQuery($title, accounts: $accountIds)';
}

DateTime? _parseNullableDate(Object? value) =>
    value == null ? null : DateTime.parse(value as String);

/// Which Accounts a query covers is a set, not a sequence — the Query
/// Builder derives [accountIds] from a `Set` of checkboxes, so two queries
/// covering the same Accounts in a different order must still compare equal.
bool _sameAccounts(List<String> a, List<String> b) {
  final setA = a.toSet();
  final setB = b.toSet();
  return setA.length == a.length && // neither list holds a duplicate id
      setB.length == b.length &&
      setA.length == setB.length &&
      setA.containsAll(setB);
}
