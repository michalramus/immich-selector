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
