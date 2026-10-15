import 'package:flutter_test/flutter_test.dart';
import 'package:immich_selector/core/immich/album.dart';
import 'package:immich_selector/core/immich/bulk_id_result.dart';
import 'package:immich_selector/core/immich/immich_asset.dart';
import 'package:immich_selector/core/immich/immich_client.dart';
import 'package:immich_selector/core/immich/immich_failure.dart';
import 'package:immich_selector/core/immich/immich_user.dart';
import 'package:immich_selector/core/immich/search.dart';
import 'package:immich_selector/core/immich/server_version.dart';
import 'package:immich_selector/core/immich/transport.dart';

import '../../support/fake_transport.dart';

Map<String, Object?> _user(String id, String name) => {
  'id': id,
  'name': name,
  'email': '$id@example.com',
};

/// The `filter` branch of a [TransportRequest]'s JSON body, for tests that
/// inspect one field of it in isolation rather than the whole body.
Map<String, Object?> _filterOf(TransportRequest request) =>
    (request.jsonBody! as Map<String, Object?>)['filter']!
        as Map<String, Object?>;

void main() {
  late FakeTransport transport;
  late ImmichClient client;

  setUp(() {
    transport = FakeTransport();
    client = ImmichClient(
      baseUrl: Uri.parse('https://immich.example/api'),
      transport: transport,
    );
  });

  group('serverVersion', () {
    test('reads the version the server reports', () async {
      transport.stubJson('/server/version', {
        'major': 3,
        'minor': 3,
        'patch': 1,
      });

      expect(await client.serverVersion(), const ServerVersion(3, 3, 1));
    });

    test('asks the version endpoint without an API key', () async {
      transport.stubJson('/server/version', {
        'major': 3,
        'minor': 3,
        'patch': 1,
      });

      await client.serverVersion();

      expect(transport.lastRequest.method, 'GET');
      expect(transport.lastRequest.path, '/server/version');
      expect(transport.lastRequest.headers, isNot(contains('x-api-key')));
    });
  });

  group('assertSupportedServer', () {
    test('accepts the minimum supported version', () async {
      transport.stubJson('/server/version', {
        'major': 3,
        'minor': 2,
        'patch': 0,
      });

      expect(
        await client.assertSupportedServer(),
        ImmichClient.minimumServerVersion,
      );
    });

    test('refuses a server older than the search API it depends on', () async {
      transport.stubJson('/server/version', {
        'major': 3,
        'minor': 1,
        'patch': 9,
      });

      await expectLater(
        client.assertSupportedServer(),
        throwsA(
          isA<ServerTooOld>()
              .having((f) => f.found, 'found', const ServerVersion(3, 1, 9))
              .having(
                (f) => f.message,
                'message',
                allOf(contains('3.1.9'), contains('3.2.0')),
              ),
        ),
      );
    });
  });

  group('currentUser', () {
    const payload = {
      'id': 'user-1',
      'name': 'Michal',
      'email': 'michal@example.com',
      'avatarColor': 'primary',
    };

    test('reads the user the key belongs to', () async {
      transport.stubJson('/users/me', payload);

      expect(
        await client.currentUser(apiKey: 'secret'),
        const ImmichUser(
          id: 'user-1',
          name: 'Michal',
          email: 'michal@example.com',
        ),
      );
    });

    test('sends the key in the x-api-key header, never the query', () async {
      transport.stubJson('/users/me', payload);

      await client.currentUser(apiKey: 'secret');

      expect(transport.lastRequest.headers['x-api-key'], 'secret');
      expect(transport.lastRequest.query, isEmpty);
      expect(transport.lastRequest.path, '/users/me');
    });
  });

  group('albums', () {
    final payload = [
      {
        'id': 'album-1',
        'albumName': 'Summer 2020',
        'assetCount': 42,
        'createdAt': '2020-06-01T00:00:00.000Z',
        'updatedAt': '2020-08-31T00:00:00.000Z',
        'startDate': '2020-06-01T00:00:00.000Z',
        'endDate': '2020-08-31T00:00:00.000Z',
        // Real AlbumResponseDtos carry no `owner` field - the first
        // `albumUsers` entry is always the owner (asserted below).
        'albumUsers': [
          {'user': _user('user-michal', 'Michal'), 'role': 'editor'},
          {'user': _user('user-partner', 'Partner'), 'role': 'viewer'},
        ],
        'shared': true,
      },
    ];

    test('reads every Album the key can see', () async {
      transport.stubJson('/albums', payload);

      final albums = await client.albums(apiKey: 'secret');

      expect(albums, hasLength(1));
      final album = albums.single;
      expect(album.id, 'album-1');
      expect(album.name, 'Summer 2020');
      expect(album.assetCount, 42);
      expect(album.ownerId, 'user-michal');
      expect(album.shared, isTrue);
      expect(album.members.map((m) => m.id), ['user-michal', 'user-partner']);
      expect(album.startDate, DateTime.parse('2020-06-01T00:00:00.000Z'));
    });

    test('sends the key and no query', () async {
      transport.stubJson('/albums', payload);

      await client.albums(apiKey: 'secret');

      expect(transport.lastRequest.path, '/albums');
      expect(transport.lastRequest.headers['x-api-key'], 'secret');
      expect(transport.lastRequest.query, isEmpty);
    });

    test(
      'an empty albumUsers is UnexpectedResponse, not a raw crash',
      () async {
        transport.stubJson('/albums', [
          {
            'id': 'album-1',
            'albumName': 'Summer 2020',
            'assetCount': 42,
            'createdAt': '2020-06-01T00:00:00.000Z',
            'updatedAt': '2020-06-01T00:00:00.000Z',
            'albumUsers': <Object?>[],
            'shared': false,
          },
        ]);

        await expectLater(
          client.albums(apiKey: 'secret'),
          throwsA(isA<UnexpectedResponse>()),
        );
      },
    );
  });

  group('albumDetail', () {
    final payload = {
      'id': 'album-1',
      'albumName': 'Summer 2020',
      'assetCount': 1,
      'createdAt': '2020-06-01T00:00:00.000Z',
      'updatedAt': '2020-06-01T00:00:00.000Z',
      'albumUsers': [
        {'user': _user('user-michal', 'Michal'), 'role': 'editor'},
      ],
      'shared': false,
    };

    test('reads an Album\'s metadata with no query params', () async {
      transport.stubJson('/albums/album-1', payload);

      final detail = await client.albumDetail(
        apiKey: 'secret',
        albumId: 'album-1',
      );

      expect(transport.lastRequest.path, '/albums/album-1');
      expect(transport.lastRequest.query, isEmpty);
      expect(detail.id, 'album-1');
      expect(detail.contributorCounts, isNull);
    });

    test('reads a shared Album\'s contributor counts', () async {
      transport.stubJson('/albums/album-1', {
        ...payload,
        'shared': true,
        'contributorCounts': [
          {'userId': 'user-michal', 'assetCount': 1},
        ],
      });

      final detail = await client.albumDetail(
        apiKey: 'secret',
        albumId: 'album-1',
      );

      expect(detail.contributorCounts, [
        const ImmichContributorCount(userId: 'user-michal', assetCount: 1),
      ]);
    });
  });

  group('searchAlbumAssets', () {
    final assetJson = {
      'id': 'asset-1',
      'ownerId': 'user-michal',
      'originalFileName': 'IMG_0001.jpg',
      'fileCreatedAt': '2020-06-01T12:00:00.000Z',
      'type': 'IMAGE',
    };

    test('posts the albumIds filter, no cursor on the first page', () async {
      transport.stubJson('/search/metadata', {
        'assets': {
          'items': [assetJson],
          'count': 1,
          'total': 1,
          'nextCursor': null,
        },
        'albums': {'items': <Object?>[], 'count': 0, 'total': 0},
      });

      final page = await client.searchAlbumAssets(
        apiKey: 'secret',
        albumId: 'album-1',
      );

      expect(transport.lastRequest.path, '/search/metadata');
      expect(transport.lastRequest.method, 'POST');
      expect(transport.lastRequest.jsonBody, {
        'filter': {
          'albumIds': {
            'any': ['album-1'],
          },
        },
      });
      expect(page.assets, hasLength(1));
      expect(page.assets.single.id, 'asset-1');
      expect(page.nextCursor, isNull);
    });

    test('sends a given cursor, and surfaces the next one', () async {
      transport.stubJson('/search/metadata', {
        'assets': {
          'items': [assetJson],
          'count': 1,
          'total': 2,
          'nextCursor': 'page-2',
        },
        'albums': {'items': <Object?>[], 'count': 0, 'total': 0},
      });

      final page = await client.searchAlbumAssets(
        apiKey: 'secret',
        albumId: 'album-1',
        cursor: 'page-1',
      );

      expect(transport.lastRequest.jsonBody, {
        'filter': {
          'albumIds': {
            'any': ['album-1'],
          },
        },
        'cursor': 'page-1',
      });
      expect(page.nextCursor, 'page-2');
    });

    test('total is read from the existing fixtures too', () async {
      transport.stubJson('/search/metadata', {
        'assets': {
          'items': [assetJson],
          'count': 1,
          'total': 2,
          'nextCursor': 'page-2',
        },
        'albums': {'items': <Object?>[], 'count': 0, 'total': 0},
      });

      final page = await client.searchAlbumAssets(
        apiKey: 'secret',
        albumId: 'album-1',
      );

      expect(page.total, 2);
    });
  });

  group('searchAssets', () {
    final assetJson = {
      'id': 'asset-1',
      'ownerId': 'user-michal',
      'originalFileName': 'IMG_0001.jpg',
      'fileCreatedAt': '2020-06-01T12:00:00.000Z',
      'type': 'IMAGE',
    };

    void stubPage({String? nextCursor, int total = 1}) {
      transport.stubJson('/search/metadata', {
        'assets': {
          'items': [assetJson],
          'count': 1,
          'total': total,
          'nextCursor': nextCursor,
        },
        'albums': {'items': <Object?>[], 'count': 0, 'total': 0},
      });
    }

    test(
      'a filter with every field set sends exactly the expected body',
      () async {
        stubPage();

        await client.searchAssets(
          apiKey: 'secret',
          filter: ImmichAssetFilter(
            takenAtFrom: DateTime.utc(2020),
            takenAtTo: DateTime.utc(2021),
            inAnyAlbum: false,
            mediaType: AssetType.video,
            includeArchived: true,
            unratedOnly: true,
            hasPeople: true,
            minFileSizeBytes: 1000000,
            favorite: false,
          ),
          cursor: 'page-1',
        );

        expect(transport.lastRequest.path, '/search/metadata');
        expect(transport.lastRequest.method, 'POST');
        expect(transport.lastRequest.jsonBody, {
          'filter': {
            'takenAt': {
              'gte': '2020-01-01T00:00:00.000Z',
              'lt': '2021-01-01T00:00:00.000Z',
            },
            'hasAlbums': {'eq': false},
            'type': {'eq': 'VIDEO'},
            'visibility': {
              'in': ['timeline', 'archive'],
            },
            'rating': {'eq': null},
            'hasPeople': {'eq': true},
            'fileSizeInBytes': {'gte': 1000000},
            'isFavorite': {'eq': false},
          },
          'cursor': 'page-1',
        });
      },
    );

    test(
      'a default filter sends only the always-present visibility key',
      () async {
        stubPage();

        await client.searchAssets(
          apiKey: 'secret',
          filter: const ImmichAssetFilter(),
        );

        expect(transport.lastRequest.jsonBody, {
          'filter': {
            'visibility': {'eq': 'timeline'},
          },
        });
      },
    );

    test('includeArchived widens visibility to timeline and archive', () async {
      stubPage();

      await client.searchAssets(
        apiKey: 'secret',
        filter: const ImmichAssetFilter(includeArchived: true),
      );

      expect(_filterOf(transport.lastRequest)['visibility'], {
        'in': ['timeline', 'archive'],
      });
    });

    test('inAnyAlbum true/false/omitted controls hasAlbums', () async {
      stubPage();
      await client.searchAssets(
        apiKey: 'secret',
        filter: const ImmichAssetFilter(inAnyAlbum: true),
      );
      expect(_filterOf(transport.lastRequest)['hasAlbums'], {'eq': true});

      stubPage();
      await client.searchAssets(
        apiKey: 'secret',
        filter: const ImmichAssetFilter(inAnyAlbum: false),
      );
      expect(_filterOf(transport.lastRequest)['hasAlbums'], {'eq': false});

      stubPage();
      await client.searchAssets(
        apiKey: 'secret',
        filter: const ImmichAssetFilter(),
      );
      expect(
        _filterOf(transport.lastRequest).containsKey('hasAlbums'),
        isFalse,
      );
    });

    test('unratedOnly sends rating eq null', () async {
      stubPage();

      await client.searchAssets(
        apiKey: 'secret',
        filter: const ImmichAssetFilter(unratedOnly: true),
      );

      expect(_filterOf(transport.lastRequest)['rating'], {'eq': null});
    });

    test('no cursor on the first page', () async {
      stubPage();

      await client.searchAssets(
        apiKey: 'secret',
        filter: const ImmichAssetFilter(),
      );

      expect(
        (transport.lastRequest.jsonBody! as Map).containsKey('cursor'),
        isFalse,
      );
    });

    test(
      'sends a given cursor, and surfaces the next one and the total',
      () async {
        stubPage(nextCursor: 'page-2', total: 5);

        final page = await client.searchAssets(
          apiKey: 'secret',
          filter: const ImmichAssetFilter(),
          cursor: 'page-1',
        );

        expect((transport.lastRequest.jsonBody! as Map)['cursor'], 'page-1');
        expect(page.nextCursor, 'page-2');
        expect(page.total, 5);
        expect(page.assets, hasLength(1));
      },
    );
  });

  group('searchStatistics', () {
    test(
      'posts the filter to /search/statistics and returns the total',
      () async {
        transport.stubJson('/search/statistics', {'total': 42});

        final total = await client.searchStatistics(
          apiKey: 'secret',
          filter: const ImmichAssetFilter(inAnyAlbum: false),
        );

        expect(transport.lastRequest.path, '/search/statistics');
        expect(transport.lastRequest.method, 'POST');
        expect(transport.lastRequest.jsonBody, {
          'filter': {
            'hasAlbums': {'eq': false},
            'visibility': {'eq': 'timeline'},
          },
        });
        expect(total, 42);
      },
    );

    test(
      'sends no cursor field at all - this endpoint has no paging',
      () async {
        transport.stubJson('/search/statistics', {'total': 0});

        await client.searchStatistics(
          apiKey: 'secret',
          filter: const ImmichAssetFilter(),
        );

        expect(
          (transport.lastRequest.jsonBody! as Map).containsKey('cursor'),
          isFalse,
        );
      },
    );
  });

  group('ImmichAssetFilter.toFilterJson', () {
    test('an empty filter has only the always-present visibility key', () {
      expect(const ImmichAssetFilter().toFilterJson(), {
        'visibility': {'eq': 'timeline'},
      });
    });

    test('takenAtFrom alone sends only gte', () {
      expect(
        ImmichAssetFilter(takenAtFrom: DateTime.utc(2020))
            .toFilterJson()['takenAt'],
        {'gte': '2020-01-01T00:00:00.000Z'},
      );
    });

    test('takenAtTo alone sends only lt', () {
      expect(
        ImmichAssetFilter(takenAtTo: DateTime.utc(2021))
            .toFilterJson()['takenAt'],
        {'lt': '2021-01-01T00:00:00.000Z'},
      );
    });

    test('mediaType maps to an uppercase type.eq', () {
      expect(
        const ImmichAssetFilter(mediaType: AssetType.image)
            .toFilterJson()['type'],
        {'eq': 'IMAGE'},
      );
    });

    test('hasPeople and favorite pass their tri-state value through', () {
      final json = const ImmichAssetFilter(
        hasPeople: false,
        favorite: true,
      ).toFilterJson();

      expect(json['hasPeople'], {'eq': false});
      expect(json['isFavorite'], {'eq': true});
    });

    test('minFileSizeBytes sends a gte-only fileSizeInBytes filter', () {
      expect(
        const ImmichAssetFilter(minFileSizeBytes: 500)
            .toFilterJson()['fileSizeInBytes'],
        {'gte': 500},
      );
    });

    test('no deprecated flat fields ever appear, whatever is set', () {
      final json = ImmichAssetFilter(
        takenAtFrom: DateTime.utc(2020),
        takenAtTo: DateTime.utc(2021),
        inAnyAlbum: true,
        mediaType: AssetType.image,
        includeArchived: true,
        unratedOnly: true,
        hasPeople: true,
        minFileSizeBytes: 1,
        favorite: true,
      ).toFilterJson();

      // Names that only ever appear in the deprecated flat-field form, never
      // in the structured `filter` branch - unlike `type`/`isFavorite`/
      // `rating`, which exist in both but as a bare value there vs. an
      // `{eq: ...}` object here.
      const deprecatedOnlyFields = {
        'isArchived',
        'takenBefore',
        'takenAfter',
        'isNotInAlbum',
        'personIds',
        'albumIds',
      };
      expect(json.keys.toSet().intersection(deprecatedOnlyFields), isEmpty);
    });
  });

  group('stack', () {
    test('reads the Stack\'s full membership', () async {
      transport.stubJson('/stacks/stack-1', {
        'id': 'stack-1',
        'primaryAssetId': 'asset-1',
        'assets': [
          {
            'id': 'asset-1',
            'ownerId': 'user-michal',
            'originalFileName': 'IMG_0001.jpg',
            'fileCreatedAt': '2020-06-01T12:00:00.000Z',
            'type': 'IMAGE',
          },
          {
            'id': 'asset-2',
            'ownerId': 'user-michal',
            'originalFileName': 'IMG_0001.raw',
            'fileCreatedAt': '2020-06-01T12:00:00.000Z',
            'type': 'IMAGE',
          },
        ],
      });

      final stack = await client.stack(apiKey: 'secret', stackId: 'stack-1');

      expect(stack.primaryAssetId, 'asset-1');
      expect(stack.assets.map((a) => a.id), ['asset-1', 'asset-2']);
      expect(transport.lastRequest.path, '/stacks/stack-1');
      expect(transport.lastRequest.headers['x-api-key'], 'secret');
    });
  });

  group('assetDetail', () {
    test('reads full EXIF, GPS, file size and people', () async {
      transport.stubJson('/assets/asset-1', {
        'originalPath': '/photos/2024/IMG_0001.jpg',
        'width': 4032,
        'height': 3024,
        'people': [
          {'id': 'person-1', 'name': 'Alex'},
        ],
        'exifInfo': {
          'fileSizeInByte': 5242880,
          'iso': 400,
          'fNumber': 2.8,
          'exposureTime': '1/125',
          'lensModel': 'RF35mm F1.8',
          'latitude': 51.5,
          'longitude': -0.12,
          'city': 'London',
          'country': 'United Kingdom',
        },
      });

      final detail = await client.assetDetail(
        apiKey: 'secret',
        assetId: 'asset-1',
      );

      expect(detail.originalPath, '/photos/2024/IMG_0001.jpg');
      expect(detail.width, 4032);
      expect(detail.height, 3024);
      expect(detail.people, ['Alex']);
      expect(detail.fileSizeInByte, 5242880);
      expect(detail.iso, 400);
      expect(detail.fNumber, 2.8);
      expect(detail.exposureTime, '1/125');
      expect(detail.lensModel, 'RF35mm F1.8');
      expect(detail.hasGps, isTrue);
      expect(detail.locationLabel, 'London, United Kingdom');
    });

    test('hits GET /assets/{id} with the key and no query', () async {
      transport.stubJson('/assets/asset-1', {
        'originalPath': '/photos/2024/IMG_0001.jpg',
        'width': null,
        'height': null,
      });

      await client.assetDetail(apiKey: 'secret', assetId: 'asset-1');

      expect(transport.lastRequest.method, 'GET');
      expect(transport.lastRequest.path, '/assets/asset-1');
      expect(transport.lastRequest.headers['x-api-key'], 'secret');
      expect(transport.lastRequest.query, isEmpty);
    });

    test('a 401 is a rejected key, same as any other endpoint', () async {
      transport.stubStatus('/assets/asset-1', 401);

      await expectLater(
        client.assetDetail(apiKey: 'secret', assetId: 'asset-1'),
        throwsA(isA<ApiKeyRejected>()),
      );
    });
  });

  group('albumsContaining', () {
    final payload = [
      {
        'id': 'album-1',
        'albumName': 'Summer 2020',
        'assetCount': 42,
        'createdAt': '2020-06-01T00:00:00.000Z',
        'updatedAt': '2020-08-31T00:00:00.000Z',
        'albumUsers': [
          {'user': _user('user-michal', 'Michal'), 'role': 'editor'},
        ],
        'shared': false,
      },
    ];

    test('reads every Album the Asset belongs to', () async {
      transport.stubJson('/albums', payload);

      final albums = await client.albumsContaining(
        apiKey: 'secret',
        assetId: 'asset-1',
      );

      expect(albums, hasLength(1));
      expect(albums.single.name, 'Summer 2020');
    });

    test('asks /albums with assetId as a query parameter', () async {
      transport.stubJson('/albums', payload);

      await client.albumsContaining(apiKey: 'secret', assetId: 'asset-1');

      expect(transport.lastRequest.path, '/albums');
      expect(transport.lastRequest.query, {'assetId': 'asset-1'});
      expect(transport.lastRequest.headers['x-api-key'], 'secret');
    });
  });

  group('thumbnailBytes', () {
    final bytes = [0xFF, 0xD8, 0xFF, 0xD9];

    test('returns the bytes the server served', () async {
      transport.stubBytes('/assets/asset-1/thumbnail', bytes);

      final result = await client.thumbnailBytes(
        apiKey: 'secret',
        assetId: 'asset-1',
        size: ThumbnailSize.thumbnail,
      );

      expect(result, bytes);
    });

    test('asks for size=thumbnail for the filmstrip rendition', () async {
      transport.stubBytes('/assets/asset-1/thumbnail', bytes);

      await client.thumbnailBytes(
        apiKey: 'secret',
        assetId: 'asset-1',
        size: ThumbnailSize.thumbnail,
      );

      expect(transport.lastRequest.query, {'size': 'thumbnail'});
      expect(transport.lastRequest.headers['x-api-key'], 'secret');
    });

    test('asks for size=preview for the viewer rendition', () async {
      transport.stubBytes('/assets/asset-1/thumbnail', bytes);

      await client.thumbnailBytes(
        apiKey: 'secret',
        assetId: 'asset-1',
        size: ThumbnailSize.preview,
      );

      expect(transport.lastRequest.query, {'size': 'preview'});
    });

    test('a 401 is a rejected key, same as any other endpoint', () async {
      transport.stubBytes('/assets/asset-1/thumbnail', bytes, statusCode: 401);

      await expectLater(
        client.thumbnailBytes(
          apiKey: 'secret',
          assetId: 'asset-1',
          size: ThumbnailSize.preview,
        ),
        throwsA(isA<ApiKeyRejected>()),
      );
    });
  });

  group('originalBytes', () {
    final bytes = [0xFF, 0xD8, 0xFF, 0xD9];

    test('returns the bytes the server served', () async {
      transport.stubBytes('/assets/asset-1/original', bytes);

      final result = await client.originalBytes(
        apiKey: 'secret',
        assetId: 'asset-1',
      );

      expect(result, bytes);
    });

    test('hits the original endpoint with no size query', () async {
      transport.stubBytes('/assets/asset-1/original', bytes);

      await client.originalBytes(apiKey: 'secret', assetId: 'asset-1');

      expect(transport.lastRequest.path, '/assets/asset-1/original');
      expect(transport.lastRequest.query, isEmpty);
      expect(transport.lastRequest.headers['x-api-key'], 'secret');
    });

    test('a 401 is a rejected key, same as any other endpoint', () async {
      transport.stubBytes('/assets/asset-1/original', bytes, statusCode: 401);

      await expectLater(
        client.originalBytes(apiKey: 'secret', assetId: 'asset-1'),
        throwsA(isA<ApiKeyRejected>()),
      );
    });
  });

  group('deleteAssets', () {
    test('sends ids with no force field when force is omitted', () async {
      transport.stubStatus('/assets', 204);

      await client.deleteAssets(
        apiKey: 'secret',
        assetIds: ['asset-1', 'asset-2'],
      );

      expect(transport.lastRequest.method, 'DELETE');
      expect(transport.lastRequest.path, '/assets');
      expect(transport.lastRequest.headers['x-api-key'], 'secret');
      expect(transport.lastRequest.jsonBody, {
        'ids': ['asset-1', 'asset-2'],
      });
    });

    test('sends force only when explicitly asked for', () async {
      transport.stubStatus('/assets', 204);

      await client.deleteAssets(
        apiKey: 'secret',
        assetIds: ['asset-1'],
        force: true,
      );

      expect(transport.lastRequest.jsonBody, {
        'ids': ['asset-1'],
        'force': true,
      });
    });

    test('succeeds on a 204 with no body to decode', () async {
      transport.stubStatus('/assets', 204);

      await expectLater(
        client.deleteAssets(apiKey: 'secret', assetIds: ['asset-1']),
        completes,
      );
    });

    test('a 401 is a rejected key, same as any other endpoint', () async {
      transport.stubStatus('/assets', 401);

      await expectLater(
        client.deleteAssets(apiKey: 'secret', assetIds: ['asset-1']),
        throwsA(isA<ApiKeyRejected>()),
      );
    });

    test('a 403 is also a rejected key', () async {
      transport.stubStatus('/assets', 403);

      await expectLater(
        client.deleteAssets(apiKey: 'secret', assetIds: ['asset-1']),
        throwsA(isA<ApiKeyRejected>()),
      );
    });

    test('a 400 (an unretried batch) is UnexpectedResponse', () async {
      transport.stubStatus('/assets', 400);

      await expectLater(
        client.deleteAssets(apiKey: 'secret', assetIds: ['asset-1']),
        throwsA(isA<UnexpectedResponse>()),
      );
    });

    test(
      'an unreachable server is reported as such, not a rejected key',
      () async {
        transport.stubUnreachable('connection refused');

        await expectLater(
          client.deleteAssets(apiKey: 'secret', assetIds: ['asset-1']),
          throwsA(isA<ServerUnreachable>()),
        );
      },
    );
  });

  group('removeAssetsFromAlbum', () {
    test('sends the ids to the album assets endpoint', () async {
      transport.stubJson('/albums/album-1/assets', [
        {'id': 'asset-1', 'success': true},
      ]);

      await client.removeAssetsFromAlbum(
        apiKey: 'secret',
        albumId: 'album-1',
        assetIds: ['asset-1'],
      );

      expect(transport.lastRequest.method, 'DELETE');
      expect(transport.lastRequest.path, '/albums/album-1/assets');
      expect(transport.lastRequest.headers['x-api-key'], 'secret');
      expect(transport.lastRequest.jsonBody, {
        'ids': ['asset-1'],
      });
    });

    test('parses a mixed success/error response per Asset', () async {
      transport.stubJson('/albums/album-1/assets', [
        {'id': 'asset-1', 'success': true},
        {
          'id': 'asset-2',
          'success': false,
          'error': 'no_permission',
          'errorMessage': 'Not an editor',
        },
      ]);

      final results = await client.removeAssetsFromAlbum(
        apiKey: 'secret',
        albumId: 'album-1',
        assetIds: ['asset-1', 'asset-2'],
      );

      expect(results, [
        const ImmichBulkIdResult(id: 'asset-1', success: true),
        const ImmichBulkIdResult(
          id: 'asset-2',
          success: false,
          error: 'no_permission',
          errorMessage: 'Not an editor',
        ),
      ]);
    });

    test('a 401 is a rejected key, same as any other endpoint', () async {
      transport.stubStatus('/albums/album-1/assets', 401);

      await expectLater(
        client.removeAssetsFromAlbum(
          apiKey: 'secret',
          albumId: 'album-1',
          assetIds: ['asset-1'],
        ),
        throwsA(isA<ApiKeyRejected>()),
      );
    });
  });

  group('videoPlaybackUrl', () {
    test('points at the video playback endpoint under the server root', () {
      expect(
        client.videoPlaybackUrl('asset-1'),
        Uri.parse('https://immich.example/api/assets/asset-1/video/playback'),
      );
    });

    test('never touches transport - mpv streams it directly', () async {
      client.videoPlaybackUrl('asset-1');

      expect(transport.requests, isEmpty);
    });
  });

  group('failures are distinguishable', () {
    test('an unreachable server is not a rejected key', () async {
      transport.stubUnreachable('connection refused');

      await expectLater(
        client.currentUser(apiKey: 'secret'),
        throwsA(isA<ServerUnreachable>()),
      );
    });

    test('a 401 is a rejected key', () async {
      transport.stubStatus('/users/me', 401);

      await expectLater(
        client.currentUser(apiKey: 'secret'),
        throwsA(isA<ApiKeyRejected>()),
      );
    });

    test('a 403 is also a rejected key', () async {
      transport.stubStatus('/users/me', 403);

      await expectLater(
        client.currentUser(apiKey: 'secret'),
        throwsA(isA<ApiKeyRejected>()),
      );
    });

    test('a 500 is neither', () async {
      transport.stubStatus('/users/me', 500);

      await expectLater(
        client.currentUser(apiKey: 'secret'),
        throwsA(isA<UnexpectedResponse>()),
      );
    });

    test('an unparseable body is reported, not thrown raw', () async {
      transport.stubRaw('/users/me', '<html>nope</html>');

      await expectLater(
        client.currentUser(apiKey: 'secret'),
        throwsA(isA<UnexpectedResponse>()),
      );
    });

    test('valid JSON of the wrong shape is reported, not a crash', () async {
      // What a reverse proxy or a non-Immich host behind the URL would say.
      transport.stubJson('/server/version', {'error': 'bad gateway'});

      await expectLater(
        client.serverVersion(),
        throwsA(isA<UnexpectedResponse>()),
      );
    });

    test('a user payload missing a field is reported, not a crash', () async {
      transport.stubJson('/users/me', {'id': 'user-1', 'name': 'Michal'});

      await expectLater(
        client.currentUser(apiKey: 'secret'),
        throwsA(isA<UnexpectedResponse>()),
      );
    });

    test('a GET carries no content-type-bearing body', () async {
      transport.stubJson('/server/version', {
        'major': 3,
        'minor': 3,
        'patch': 0,
      });

      await client.serverVersion();

      expect(transport.lastRequest.jsonBody, isNull);
    });
  });
}
