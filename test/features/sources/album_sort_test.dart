import 'package:flutter_test/flutter_test.dart';
import 'package:immich_selector/features/sources/album.dart';
import 'package:immich_selector/features/sources/album_sort.dart';

Album _album({
  required String id,
  String name = 'Album',
  int assetCount = 1,
  DateTime? createdAt,
  DateTime? updatedAt,
  DateTime? startDate,
  DateTime? endDate,
  String ownerId = 'user-michal',
  String ownerName = 'Michal',
}) => Album(
  id: id,
  name: name,
  assetCount: assetCount,
  createdAt: createdAt ?? DateTime(2024),
  updatedAt: updatedAt ?? DateTime(2024),
  startDate: startDate,
  endDate: endDate,
  viewingAccountId: ownerId,
  owners: [
    Owner(
      id: ownerId,
      displayName: ownerName,
      assetCount: assetCount,
      hasAccount: true,
    ),
  ],
);

void main() {
  group('sortAlbums', () {
    test('by title, ascending', () {
      final albums = [
        _album(id: '1', name: 'Zebra'),
        _album(id: '2', name: 'Alpha'),
      ];

      final sorted = sortAlbums(
        albums,
        sortBy: AlbumSortBy.title,
        order: SortOrder.asc,
      );

      expect(sorted.map((a) => a.name), ['Alpha', 'Zebra']);
    });

    test('by title, descending', () {
      final albums = [
        _album(id: '1', name: 'Alpha'),
        _album(id: '2', name: 'Zebra'),
      ];

      final sorted = sortAlbums(
        albums,
        sortBy: AlbumSortBy.title,
        order: SortOrder.desc,
      );

      expect(sorted.map((a) => a.name), ['Zebra', 'Alpha']);
    });

    test('by item count', () {
      final albums = [
        _album(id: '1', assetCount: 5),
        _album(id: '2', assetCount: 20),
      ];

      final sorted = sortAlbums(
        albums,
        sortBy: AlbumSortBy.itemCount,
        order: SortOrder.desc,
      );

      expect(sorted.map((a) => a.id), ['2', '1']);
    });

    test('by date modified', () {
      final albums = [
        _album(id: 'old', updatedAt: DateTime(2020)),
        _album(id: 'new', updatedAt: DateTime(2024)),
      ];

      final sorted = sortAlbums(
        albums,
        sortBy: AlbumSortBy.dateModified,
        order: SortOrder.desc,
      );

      expect(sorted.map((a) => a.id), ['new', 'old']);
    });

    test('by date created', () {
      final albums = [
        _album(id: 'old', createdAt: DateTime(2020)),
        _album(id: 'new', createdAt: DateTime(2024)),
      ];

      final sorted = sortAlbums(
        albums,
        sortBy: AlbumSortBy.dateCreated,
        order: SortOrder.asc,
      );

      expect(sorted.map((a) => a.id), ['old', 'new']);
    });

    test('by most recent photo, using endDate - an Album with no dated Assets sorts last', () {
      final albums = [
        _album(id: 'dated', endDate: DateTime(2022)),
        _album(id: 'undated'),
      ];

      final sorted = sortAlbums(
        albums,
        sortBy: AlbumSortBy.mostRecentPhoto,
        order: SortOrder.asc,
      );

      expect(sorted.map((a) => a.id), ['dated', 'undated']);
    });

    test('by oldest photo, using startDate', () {
      final albums = [
        _album(id: 'later', startDate: DateTime(2022)),
        _album(id: 'earlier', startDate: DateTime(2010)),
      ];

      final sorted = sortAlbums(
        albums,
        sortBy: AlbumSortBy.oldestPhoto,
        order: SortOrder.asc,
      );

      expect(sorted.map((a) => a.id), ['earlier', 'later']);
    });
  });

  group('AlbumSortBy.defaultOrder', () {
    test('Title defaults ascending, everything else descending', () {
      expect(AlbumSortBy.title.defaultOrder, SortOrder.asc);
      for (final sortBy in AlbumSortBy.values) {
        if (sortBy == AlbumSortBy.title) continue;
        expect(sortBy.defaultOrder, SortOrder.desc, reason: sortBy.name);
      }
    });
  });

  group('nextOrder', () {
    test('selecting the current option flips its order', () {
      final result = nextOrder(
        selected: AlbumSortBy.title,
        current: AlbumSortBy.title,
        currentOrder: SortOrder.asc,
        defaultOrderFor: (o) => o.defaultOrder,
      );

      expect(result, SortOrder.desc);
    });

    test('selecting a different option resets to its own default', () {
      final result = nextOrder(
        selected: AlbumSortBy.itemCount,
        current: AlbumSortBy.title,
        currentOrder: SortOrder.desc,
        defaultOrderFor: (o) => o.defaultOrder,
      );

      expect(result, AlbumSortBy.itemCount.defaultOrder);
    });
  });

  group('AlbumGroupBy.isDisabledFor', () {
    test('Year is disabled for date-created/modified sorts, nothing else', () {
      expect(AlbumGroupBy.year.isDisabledFor(AlbumSortBy.dateCreated), isTrue);
      expect(AlbumGroupBy.year.isDisabledFor(AlbumSortBy.dateModified), isTrue);
      expect(
        AlbumGroupBy.year.isDisabledFor(AlbumSortBy.mostRecentPhoto),
        isFalse,
      );
      expect(AlbumGroupBy.none.isDisabledFor(AlbumSortBy.dateCreated), isFalse);
      expect(
        AlbumGroupBy.owner.isDisabledFor(AlbumSortBy.dateCreated),
        isFalse,
      );
    });
  });

  group('groupAlbums', () {
    test('none yields a single "Albums" group with everything', () {
      final albums = [_album(id: '1'), _album(id: '2')];

      final groups = groupAlbums(
        albums,
        groupBy: AlbumGroupBy.none,
        order: SortOrder.asc,
        currentSortBy: AlbumSortBy.title,
      );

      expect(groups, hasLength(1));
      expect(groups.single.albums, albums);
    });

    test('year groups by endDate when not sorted by oldest photo', () {
      final albums = [
        _album(id: 'y2021', endDate: DateTime(2021, 6)),
        _album(id: 'y2023', endDate: DateTime(2023, 6)),
      ];

      final groups = groupAlbums(
        albums,
        groupBy: AlbumGroupBy.year,
        order: SortOrder.desc,
        currentSortBy: AlbumSortBy.mostRecentPhoto,
      );

      expect(groups.map((g) => g.name), ['2023', '2021']);
    });

    test('year groups by startDate when sorted by oldest photo', () {
      final albums = [
        _album(
          id: 'starts-2021',
          startDate: DateTime(2021, 6),
          endDate: DateTime(2023, 1),
        ),
      ];

      final groups = groupAlbums(
        albums,
        groupBy: AlbumGroupBy.year,
        order: SortOrder.desc,
        currentSortBy: AlbumSortBy.oldestPhoto,
      );

      expect(groups.single.name, '2021');
    });

    test('an undated Album\'s year group sorts last regardless of order', () {
      final albums = [
        _album(id: 'dated', endDate: DateTime(2022, 6)),
        _album(id: 'undated'),
      ];

      final asc = groupAlbums(
        albums,
        groupBy: AlbumGroupBy.year,
        order: SortOrder.asc,
        currentSortBy: AlbumSortBy.mostRecentPhoto,
      );
      final desc = groupAlbums(
        albums,
        groupBy: AlbumGroupBy.year,
        order: SortOrder.desc,
        currentSortBy: AlbumSortBy.mostRecentPhoto,
      );

      expect(asc.last.name, unknownYearLabel);
      expect(desc.last.name, unknownYearLabel);
    });

    test('owner groups by the first Owner, named by display name', () {
      final albums = [
        _album(id: '1', ownerId: 'user-a', ownerName: 'Alice'),
        _album(id: '2', ownerId: 'user-b', ownerName: 'Bob'),
        _album(id: '3', ownerId: 'user-a', ownerName: 'Alice'),
      ];

      final groups = groupAlbums(
        albums,
        groupBy: AlbumGroupBy.owner,
        order: SortOrder.asc,
        currentSortBy: AlbumSortBy.title,
      );

      expect(groups.map((g) => g.name), ['Alice', 'Bob']);
      expect(groups.first.albums.map((a) => a.id), ['1', '3']);
    });
  });
}
