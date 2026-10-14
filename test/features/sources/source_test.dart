import 'package:flutter_test/flutter_test.dart';
import 'package:immich_selector/features/sources/album.dart';
import 'package:immich_selector/features/sources/source.dart';
import 'package:immich_selector/features/sources/timeline_query.dart';

void main() {
  group('Source.executionKey', () {
    test('AlbumSource is prefixed with the Album id', () {
      final source = AlbumSource(_album('album-1'));

      expect(source.executionKey, 'album:album-1');
    });

    test('TimelineQuerySource is prefixed with the query\'s own key', () {
      final query = TimelineQuery.year(2020, accountIds: const ['user-michal']);
      final source = TimelineQuerySource(query);

      expect(source.executionKey, 'query:${query.executionKey}');
    });
  });

  group('Source.toJson/fromJson', () {
    test('round-trips an AlbumSource, owners included', () {
      final source = AlbumSource(
        Album(
          id: 'album-1',
          name: 'Test Album',
          assetCount: 3,
          viewingAccountId: 'account-1',
          createdAt: DateTime(2026, 1, 1),
          updatedAt: DateTime(2026, 1, 2),
          startDate: DateTime(2025, 6, 1),
          endDate: DateTime(2025, 6, 30),
          thumbnailAssetId: 'asset-thumb',
          owners: const [
            Owner(
              id: 'user-michal',
              displayName: 'Michal',
              assetCount: 2,
              hasAccount: true,
            ),
            Owner(
              id: 'user-guest',
              displayName: 'Guest',
              assetCount: 1,
              hasAccount: false,
            ),
          ],
        ),
      );

      final restored = Source.fromJson(source.toJson());

      expect(restored, source);
    });

    test('round-trips an Album with no dates/thumbnail/owners', () {
      final source = AlbumSource(_album('album-1'));

      final restored = Source.fromJson(source.toJson());

      expect(restored, source);
    });

    test('round-trips a TimelineQuerySource', () {
      final source = TimelineQuerySource(
        TimelineQuery.year(2020, accountIds: const ['user-michal']),
      );

      final restored = Source.fromJson(source.toJson());

      expect(restored, source);
    });

    test('rejects an unknown Source type', () {
      expect(
        () => Source.fromJson(const {'type': 'bogus'}),
        throwsFormatException,
      );
    });
  });
}

Album _album(String id) => Album(
  id: id,
  name: 'Album $id',
  assetCount: 0,
  viewingAccountId: 'account-1',
  owners: const [],
  createdAt: DateTime(2026, 1, 1),
  updatedAt: DateTime(2026, 1, 1),
);
