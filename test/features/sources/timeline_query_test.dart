import 'package:flutter_test/flutter_test.dart';
import 'package:immich_selector/core/immich/immich_asset.dart';
import 'package:immich_selector/core/immich/search.dart';
import 'package:immich_selector/features/sources/timeline_query.dart';

void main() {
  group('TimelineQuery.toJson/fromJson', () {
    test('round-trips every field, persisted Source definition (#9)', () {
      final query = TimelineQuery(
        accountIds: const ['user-michal', 'user-wife'],
        takenAtFrom: DateTime(2020, 1, 1),
        takenAtTo: DateTime(2021, 1, 1),
        inAnyAlbum: false,
        mediaType: AssetType.video,
        includeArchived: true,
        unratedOnly: true,
        hasPeople: true,
        minFileSizeBytes: 1024,
        favorite: false,
        sortDescending: true,
      );

      final restored = TimelineQuery.fromJson(query.toJson());

      expect(restored, query);
    });

    test('round-trips every field at its absent/default value', () {
      const query = TimelineQuery(accountIds: ['user-michal']);

      final restored = TimelineQuery.fromJson(query.toJson());

      expect(restored, query);
    });
  });

  group('TimelineQuery.year', () {
    test('bounds the whole year, exclusive upper bound', () {
      final query = TimelineQuery.year(2020, accountIds: const ['user-michal']);

      expect(query.takenAtFrom, DateTime(2020));
      expect(query.takenAtTo, DateTime(2021));
    });
  });

  group('TimelineQuery.month', () {
    test('bounds a single month', () {
      final query = TimelineQuery.month(
        2020,
        6,
        accountIds: const ['user-michal'],
      );

      expect(query.takenAtFrom, DateTime(2020, 6));
      expect(query.takenAtTo, DateTime(2020, 7));
    });

    test('December rolls over into January of the next year', () {
      final query = TimelineQuery.month(
        2020,
        12,
        accountIds: const ['user-michal'],
      );

      expect(query.takenAtFrom, DateTime(2020, 12));
      expect(query.takenAtTo, DateTime(2021));
    });
  });

  group('TimelineQuery.range', () {
    test('bounds an inclusive end day with an exclusive upper bound', () {
      final query = TimelineQuery.range(
        DateTime(2020, 6, 15),
        DateTime(2020, 7, 2),
        accountIds: const ['user-michal'],
      );

      expect(query.takenAtFrom, DateTime(2020, 6, 15));
      expect(query.takenAtTo, DateTime(2020, 7, 3));
    });

    test('a range ending on the last day of a month rolls over cleanly', () {
      final query = TimelineQuery.range(
        DateTime(2020, 6, 1),
        DateTime(2020, 6, 30),
        accountIds: const ['user-michal'],
      );

      expect(query.takenAtTo, DateTime(2020, 7, 1));
    });
  });

  group('parseFileSizeBytes', () {
    test('converts whole megabytes to bytes', () {
      expect(parseFileSizeBytes('5', SizeUnit.mb), 5 * 1024 * 1024);
    });

    test('converts fractional gigabytes to bytes, rounded', () {
      expect(
        parseFileSizeBytes('1.5', SizeUnit.gb),
        (1.5 * 1024 * 1024 * 1024).round(),
      );
    });

    test('empty input has no minimum', () {
      expect(parseFileSizeBytes('', SizeUnit.mb), isNull);
      expect(parseFileSizeBytes('   ', SizeUnit.mb), isNull);
    });

    test('unparsable input has no minimum', () {
      expect(parseFileSizeBytes('not a number', SizeUnit.mb), isNull);
    });

    test('zero or negative input has no minimum', () {
      expect(parseFileSizeBytes('0', SizeUnit.mb), isNull);
      expect(parseFileSizeBytes('-5', SizeUnit.mb), isNull);
    });
  });

  group('toFilter', () {
    test('maps every field onto ImmichAssetFilter', () {
      final query = TimelineQuery.year(
        2020,
        accountIds: const ['user-michal'],
        inAnyAlbum: false,
        mediaType: AssetType.video,
        includeArchived: true,
        unratedOnly: true,
        hasPeople: true,
        minFileSizeBytes: 1000,
        favorite: false,
      );

      final filter = query.toFilter();

      expect(filter.takenAtFrom, DateTime(2020));
      expect(filter.takenAtTo, DateTime(2021));
      expect(filter.inAnyAlbum, isFalse);
      expect(filter.mediaType, AssetType.video);
      expect(filter.includeArchived, isTrue);
      expect(filter.unratedOnly, isTrue);
      expect(filter.hasPeople, isTrue);
      expect(filter.minFileSizeBytes, 1000);
      expect(filter.favorite, isFalse);
    });

    test('an all-time, no-extra-filters query maps to the open filter', () {
      final query = TimelineQuery(accountIds: const ['user-michal']);

      expect(
        query.toFilter().toFilterJson(),
        const ImmichAssetFilter().toFilterJson(),
      );
    });

    test('sortDescending never appears in the Immich filter', () {
      final query = TimelineQuery.year(
        2020,
        accountIds: const ['user-michal'],
        sortDescending: true,
      );

      expect(
        query.toFilter().toFilterJson(),
        TimelineQuery.year(
          2020,
          accountIds: const ['user-michal'],
        ).toFilter().toFilterJson(),
        reason:
            'sort order only changes how the merged Review Set is ordered '
            'client-side, never what is asked of Immich',
      );
    });
  });

  group('title', () {
    test('a year query', () {
      final query = TimelineQuery.year(2020, accountIds: const ['user-michal']);
      expect(query.title, '2020');
    });

    test('a month query', () {
      final query = TimelineQuery.month(
        2020,
        6,
        accountIds: const ['user-michal'],
      );
      expect(query.title, 'June 2020');
    });

    test('an all-time query', () {
      final query = TimelineQuery(accountIds: const ['user-michal']);
      expect(query.title, 'Timeline Query');
    });

    test('an arbitrary custom range shows the inclusive last day', () {
      final query = TimelineQuery(
        accountIds: const ['user-michal'],
        // takenAtTo is exclusive, so the inclusive last day is 2020-07-02.
        takenAtFrom: DateTime(2020, 6, 15),
        takenAtTo: DateTime(2020, 7, 3),
      );
      expect(query.title, '2020-06-15 – 2020-07-02');
    });
  });

  group('equality', () {
    test('structurally identical instances are equal', () {
      final a = TimelineQuery.year(2020, accountIds: const ['user-michal']);
      final b = TimelineQuery.year(2020, accountIds: const ['user-michal']);

      expect(a, b);
      expect(a.hashCode, b.hashCode);
    });

    test('a difference in accountIds makes them unequal', () {
      final a = TimelineQuery.year(2020, accountIds: const ['user-michal']);
      final b = TimelineQuery.year(2020, accountIds: const ['user-other']);

      expect(a, isNot(b));
    });

    test('accountIds in a different order is still equal', () {
      // The Query Builder derives accountIds from a Set of checkboxes, so
      // reselecting an Account can reorder it without changing which
      // Accounts the query actually covers.
      final a = TimelineQuery.year(
        2020,
        accountIds: const ['user-michal', 'user-partner'],
      );
      final b = TimelineQuery.year(
        2020,
        accountIds: const ['user-partner', 'user-michal'],
      );

      expect(a, b);
      expect(a.hashCode, b.hashCode);
    });

    test('a different number of Accounts is unequal, even as a subset', () {
      final a = TimelineQuery.year(
        2020,
        accountIds: const ['user-michal', 'user-partner'],
      );
      final b = TimelineQuery.year(2020, accountIds: const ['user-michal']);

      expect(a, isNot(b));
    });

    test('a difference in sortDescending makes them unequal', () {
      final a = TimelineQuery.year(2020, accountIds: const ['user-michal']);
      final b = TimelineQuery.year(
        2020,
        accountIds: const ['user-michal'],
        sortDescending: true,
      );

      expect(a, isNot(b));
    });
  });

  group('executionKey', () {
    test('is equal for structurally identical queries', () {
      final a = TimelineQuery.year(2020, accountIds: const ['user-michal']);
      final b = TimelineQuery.year(2020, accountIds: const ['user-michal']);

      expect(a.executionKey, b.executionKey);
    });

    test('is unaffected by accountIds order', () {
      final a = TimelineQuery.year(
        2020,
        accountIds: const ['user-michal', 'user-partner'],
      );
      final b = TimelineQuery.year(
        2020,
        accountIds: const ['user-partner', 'user-michal'],
      );

      expect(a.executionKey, b.executionKey);
    });

    test('is unaffected by sortDescending', () {
      final a = TimelineQuery.year(2020, accountIds: const ['user-michal']);
      final b = TimelineQuery.year(
        2020,
        accountIds: const ['user-michal'],
        sortDescending: true,
      );

      expect(a.executionKey, b.executionKey);
    });

    test('differs when takenAtFrom/takenAtTo differ', () {
      final a = TimelineQuery.year(2020, accountIds: const ['user-michal']);
      final b = TimelineQuery.year(2021, accountIds: const ['user-michal']);

      expect(a.executionKey, isNot(b.executionKey));
    });

    test('differs when mediaType differs', () {
      final a = TimelineQuery.year(
        2020,
        accountIds: const ['user-michal'],
        mediaType: AssetType.image,
      );
      final b = TimelineQuery.year(
        2020,
        accountIds: const ['user-michal'],
        mediaType: AssetType.video,
      );

      expect(a.executionKey, isNot(b.executionKey));
    });

    test('differs when the set of Accounts differs', () {
      final a = TimelineQuery.year(
        2020,
        accountIds: const ['user-michal', 'user-partner'],
      );
      final b = TimelineQuery.year(2020, accountIds: const ['user-michal']);

      expect(a.executionKey, isNot(b.executionKey));
    });
  });
}
