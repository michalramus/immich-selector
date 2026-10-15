import 'album.dart';

/// Ascending or descending, for both sorting and grouping Albums.
enum SortOrder {
  asc,
  desc;

  SortOrder get flipped =>
      this == SortOrder.asc ? SortOrder.desc : SortOrder.asc;
}

/// The order to switch to when [selected] is chosen while [current] is
/// selected at [currentOrder] — selecting the same option again flips the
/// order; selecting a different one resets to that option's own default.
/// Shared by the Album browser's sort and group menus.
SortOrder nextOrder<T>({
  required T selected,
  required T current,
  required SortOrder currentOrder,
  required SortOrder Function(T) defaultOrderFor,
}) => selected == current ? currentOrder.flipped : defaultOrderFor(selected);

/// How the Album browser can order Albums — mirrors Immich's own
/// `AlbumSortBy` options and labels (`web/src/lib/stores/preferences.store.ts`,
/// `web/src/lib/utils/album-utils.ts`), so a Reviewer who knows Immich's web
/// UI finds the same choices here.
enum AlbumSortBy {
  title,
  itemCount,
  dateModified,
  dateCreated,
  mostRecentPhoto,
  oldestPhoto;

  String get label => switch (this) {
    AlbumSortBy.title => 'Title',
    AlbumSortBy.itemCount => 'Number of items',
    AlbumSortBy.dateModified => 'Date modified',
    AlbumSortBy.dateCreated => 'Date created',
    AlbumSortBy.mostRecentPhoto => 'Most recent photo',
    AlbumSortBy.oldestPhoto => 'Oldest photo',
  };

  /// The order a sort option starts in the first time it's selected —
  /// selecting it again flips the current order instead.
  SortOrder get defaultOrder => switch (this) {
    AlbumSortBy.title => SortOrder.asc,
    _ => SortOrder.desc,
  };
}

/// How the Album browser can group Albums — mirrors Immich's `AlbumGroupBy`.
enum AlbumGroupBy {
  none,
  year,
  owner;

  String get label => switch (this) {
    AlbumGroupBy.none => 'No grouping',
    AlbumGroupBy.year => 'Group by year',
    AlbumGroupBy.owner => 'Group by owner',
  };

  /// Grouping by year needs a photo-date sort (most-recent/oldest) to decide
  /// which end of each Album's date range to bucket by — sorting by title,
  /// item count or the Album record's own dates has no such anchor, so
  /// Immich disables Year grouping while one of those is selected.
  bool isDisabledFor(AlbumSortBy sortBy) =>
      this == AlbumGroupBy.year &&
      (sortBy == AlbumSortBy.dateCreated || sortBy == AlbumSortBy.dateModified);

  /// The order a group option starts in the first time it's selected —
  /// selecting it again flips the current order instead.
  SortOrder get defaultOrder => switch (this) {
    AlbumGroupBy.year => SortOrder.desc,
    AlbumGroupBy.none || AlbumGroupBy.owner => SortOrder.asc,
  };
}

/// One named bucket of Albums — a year, an Owner, or (ungrouped) everything.
class AlbumGroup {
  const AlbumGroup({
    required this.id,
    required this.name,
    required this.albums,
  });

  final String id;
  final String name;
  final List<Album> albums;
}

/// Label for an Album with no dated Assets, placed last in Year grouping
/// regardless of sort order — matches Immich's `unknown_year` bucket.
const unknownYearLabel = 'Unknown Year';

List<Album> sortAlbums(
  List<Album> albums, {
  required AlbumSortBy sortBy,
  required SortOrder order,
}) {
  final sorted = albums.toList();
  final sign = order == SortOrder.desc ? -1 : 1;
  switch (sortBy) {
    case AlbumSortBy.title:
      sorted.sort((a, b) => a.name.compareTo(b.name) * sign);
    case AlbumSortBy.itemCount:
      sorted.sort((a, b) => a.assetCount.compareTo(b.assetCount) * sign);
    case AlbumSortBy.dateModified:
      sorted.sort((a, b) => a.updatedAt.compareTo(b.updatedAt) * sign);
    case AlbumSortBy.dateCreated:
      sorted.sort((a, b) => a.createdAt.compareTo(b.createdAt) * sign);
    case AlbumSortBy.mostRecentPhoto:
      sorted.sort(_byPhotoDate((a) => a.endDate, sign));
    case AlbumSortBy.oldestPhoto:
      sorted.sort(_byPhotoDate((a) => a.startDate, sign));
  }
  return sorted;
}

/// An Album with no dated Assets sorts last regardless of [sign], same as
/// Immich's `sortUnknownYearAlbums`.
int Function(Album, Album) _byPhotoDate(
  DateTime? Function(Album) date,
  int sign,
) => (a, b) {
  final dateA = date(a);
  final dateB = date(b);
  if (dateA == null) return dateB == null ? 0 : 1;
  if (dateB == null) return -1;
  return dateA.compareTo(dateB) * sign;
};

List<AlbumGroup> groupAlbums(
  List<Album> albums, {
  required AlbumGroupBy groupBy,
  required SortOrder order,
  required AlbumSortBy currentSortBy,
}) {
  switch (groupBy) {
    case AlbumGroupBy.none:
      return [AlbumGroup(id: 'albums', name: 'Albums', albums: albums)];
    case AlbumGroupBy.year:
      return _groupByYear(albums, order: order, currentSortBy: currentSortBy);
    case AlbumGroupBy.owner:
      return _groupByOwner(albums, order: order);
  }
}

List<AlbumGroup> _groupByYear(
  List<Album> albums, {
  required SortOrder order,
  required AlbumSortBy currentSortBy,
}) {
  final useStartDate = currentSortBy == AlbumSortBy.oldestPhoto;
  final byYear = <String, List<Album>>{};
  for (final album in albums) {
    final date = useStartDate ? album.startDate : album.endDate;
    final key = date == null ? unknownYearLabel : date.year.toString();
    byYear.putIfAbsent(key, () => []).add(album);
  }

  final sign = order == SortOrder.desc ? -1 : 1;
  final years = byYear.keys.toList()
    ..sort((a, b) {
      // Empty Albums stay at the end of the list regardless of order.
      if (a == unknownYearLabel) return 1;
      if (b == unknownYearLabel) return -1;
      return (int.parse(a) - int.parse(b)) * sign;
    });

  return years
      .map((year) => AlbumGroup(id: year, name: year, albums: byYear[year]!))
      .toList();
}

/// Immich pins the signed-in user's own group first/last and labels it "My
/// albums", because Immich's web UI has exactly one signed-in user. This app
/// can hold several configured Accounts at once, so there is no single "me"
/// to pin — every Owner's group just sorts alphabetically by name instead.
List<AlbumGroup> _groupByOwner(List<Album> albums, {required SortOrder order}) {
  final byOwner = <String, List<Album>>{};
  for (final album in albums) {
    byOwner.putIfAbsent(album.owners.first.id, () => []).add(album);
  }

  final sign = order == SortOrder.desc ? -1 : 1;
  final ownerIds = byOwner.keys.toList()
    ..sort((a, b) {
      final nameA = byOwner[a]!.first.owners.first.displayName;
      final nameB = byOwner[b]!.first.owners.first.displayName;
      return nameA.compareTo(nameB) * sign;
    });

  return ownerIds
      .map(
        (id) => AlbumGroup(
          id: id,
          name: byOwner[id]!.first.owners.first.displayName,
          albums: byOwner[id]!,
        ),
      )
      .toList();
}
