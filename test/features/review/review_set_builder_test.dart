import 'package:flutter_test/flutter_test.dart';
import 'package:immich_selector/core/immich/immich_asset.dart';
import 'package:immich_selector/core/immich/immich_client.dart';
import 'package:immich_selector/core/immich/stack.dart';
import 'package:immich_selector/features/review/review_set_builder.dart';

import '../../support/fake_transport.dart';

ImmichAsset _asset(
  String id, {
  String ownerId = 'user-michal',
  String filename = 'IMG.jpg',
  String capturedAt = '2020-06-01T12:00:00.000Z',
  AssetType type = AssetType.image,
  String? cameraMake,
  String? cameraModel,
  String? livePhotoVideoId,
  String? stackId,
}) => ImmichAsset(
  id: id,
  ownerId: ownerId,
  originalFileName: filename,
  fileCreatedAt: DateTime.parse(capturedAt),
  type: type,
  cameraMake: cameraMake,
  cameraModel: cameraModel,
  livePhotoVideoId: livePhotoVideoId,
  stackId: stackId,
);

void main() {
  group('buildReviewSet', () {
    test('an empty Album builds an empty Review Set', () async {
      final set = await buildReviewSet(
        const [],
        fetchStack: (_) async => throw UnimplementedError(),
        viewingAccountId: (_) => 'user-michal',
      );

      expect(set.isEmpty, isTrue);
    });

    test('an unstacked Asset is a single unstacked entry', () async {
      final set = await buildReviewSet(
        [_asset('asset-1')],
        fetchStack: (_) async => throw UnimplementedError(),
        viewingAccountId: (_) => 'user-michal',
      );

      expect(set.entries, hasLength(1));
      expect(set.entries.single.isStacked, isFalse);
    });

    test(
      'a Stack\'s primary expands to every member, each marked Stacked',
      () async {
        final stack = ImmichStack(
          id: 'stack-1',
          primaryAssetId: 'asset-primary',
          assets: [
            _asset('asset-primary', capturedAt: '2020-06-01T12:00:00.000Z'),
            _asset('asset-raw', capturedAt: '2020-06-01T12:00:01.000Z'),
          ],
        );

        final set = await buildReviewSet(
          [_asset('asset-primary', stackId: 'stack-1')],
          fetchStack: (asset) async {
            expect(asset.stackId, 'stack-1');
            return stack;
          },
          viewingAccountId: (_) => 'user-michal',
        );

        expect(set.entries, hasLength(2));
        expect(set.entries.map((e) => e.assetId), [
          'asset-primary',
          'asset-raw',
        ]);
        expect(set.entries.every((e) => e.isStacked), isTrue);
      },
    );

    test(
      'a top-level live photo motion part never appears as an entry',
      () async {
        final set = await buildReviewSet(
          [
            _asset('still', livePhotoVideoId: 'motion'),
            _asset('motion', type: AssetType.video),
          ],
          fetchStack: (_) async => throw UnimplementedError(),
          viewingAccountId: (_) => 'user-michal',
        );

        expect(set.entries.map((e) => e.assetId), ['still']);
      },
    );

    test(
      'a motion part hidden inside an expanded Stack never appears',
      () async {
        final stack = ImmichStack(
          id: 'stack-1',
          primaryAssetId: 'still',
          assets: [
            _asset('still', livePhotoVideoId: 'motion'),
            _asset('motion', type: AssetType.video),
            _asset('raw-pair'),
          ],
        );

        final set = await buildReviewSet(
          [_asset('still', stackId: 'stack-1')],
          fetchStack: (_) async => stack,
          viewingAccountId: (_) => 'user-michal',
        );

        expect(set.entries.map((e) => e.assetId), ['still', 'raw-pair']);
      },
    );

    test(
      'chronological order holds across stacked and unstacked entries',
      () async {
        final stack = ImmichStack(
          id: 'stack-1',
          primaryAssetId: 'burst-1',
          assets: [
            _asset('burst-1', capturedAt: '2020-06-15T10:00:00.000Z'),
            _asset('burst-2', capturedAt: '2020-06-15T10:00:01.000Z'),
          ],
        );

        final set = await buildReviewSet(
          [
            _asset('late', capturedAt: '2020-12-01T00:00:00.000Z'),
            _asset('burst-1', stackId: 'stack-1'),
            _asset('early', capturedAt: '2020-01-01T00:00:00.000Z'),
          ],
          fetchStack: (_) async => stack,
          viewingAccountId: (_) => 'user-michal',
        );

        expect(set.entries.map((e) => e.assetId), [
          'early',
          'burst-1',
          'burst-2',
          'late',
        ]);
      },
    );

    test(
      'descending: true reverses the whole stream, Stack members included',
      () async {
        final stack = ImmichStack(
          id: 'stack-1',
          primaryAssetId: 'burst-1',
          assets: [
            _asset('burst-1', capturedAt: '2020-06-15T10:00:00.000Z'),
            _asset('burst-2', capturedAt: '2020-06-15T10:00:01.000Z'),
          ],
        );

        final set = await buildReviewSet(
          [
            _asset('late', capturedAt: '2020-12-01T00:00:00.000Z'),
            _asset('burst-1', stackId: 'stack-1'),
            _asset('early', capturedAt: '2020-01-01T00:00:00.000Z'),
          ],
          fetchStack: (_) async => stack,
          viewingAccountId: (_) => 'user-michal',
          descending: true,
        );

        expect(set.entries.map((e) => e.assetId), [
          'late',
          'burst-2',
          'burst-1',
          'early',
        ]);
      },
    );

    test('fetchStack concurrency never exceeds 8 at a time', () async {
      var inFlight = 0;
      var maxInFlight = 0;

      final stacked = List.generate(
        20,
        (i) => _asset('primary-$i', stackId: 'stack-$i'),
      );

      await buildReviewSet(
        stacked,
        fetchStack: (asset) async {
          inFlight++;
          maxInFlight = maxInFlight < inFlight ? inFlight : maxInFlight;
          // Yield so overlapping calls actually race each other.
          await Future<void>.delayed(Duration.zero);
          inFlight--;
          final stackId = asset.stackId!;
          final index = int.parse(stackId.split('-').last);
          return ImmichStack(
            id: stackId,
            primaryAssetId: 'primary-$index',
            assets: [_asset('primary-$index')],
          );
        },
        viewingAccountId: (_) => 'user-michal',
      );

      expect(maxInFlight, lessThanOrEqualTo(8));
    });

    group('cameraLabel', () {
      test('joins make and model when both are present', () async {
        final set = await buildReviewSet(
          [_asset('asset-1', cameraMake: 'Canon', cameraModel: 'EOS R5')],
          fetchStack: (_) async => throw UnimplementedError(),
          viewingAccountId: (_) => 'user-michal',
        );

        expect(set.entries.single.cameraLabel, 'Canon EOS R5');
      });

      test('falls back to whichever of make/model is present', () async {
        final set = await buildReviewSet(
          [_asset('asset-1', cameraModel: 'EOS R5')],
          fetchStack: (_) async => throw UnimplementedError(),
          viewingAccountId: (_) => 'user-michal',
        );

        expect(set.entries.single.cameraLabel, 'EOS R5');
      });

      test('is null when neither is present', () async {
        final set = await buildReviewSet(
          [_asset('asset-1')],
          fetchStack: (_) async => throw UnimplementedError(),
          viewingAccountId: (_) => 'user-michal',
        );

        expect(set.entries.single.cameraLabel, isNull);
      });
    });

    group('viewingAccountId', () {
      test(
        'is stamped per-asset for both top-level and Stack-expanded entries',
        () async {
          final stack = ImmichStack(
            id: 'stack-1',
            primaryAssetId: 'primary',
            assets: [
              _asset('primary', ownerId: 'user-alex', stackId: 'stack-1'),
              _asset('secondary', ownerId: 'user-sam'),
            ],
          );

          final set = await buildReviewSet(
            [
              _asset('top-level', ownerId: 'user-michal'),
              _asset('primary', ownerId: 'user-alex', stackId: 'stack-1'),
            ],
            fetchStack: (_) async => stack,
            viewingAccountId: (asset) => asset.ownerId,
          );

          final byId = {for (final e in set.entries) e.assetId: e};
          expect(byId['top-level']!.viewingAccountId, 'user-michal');
          expect(byId['primary']!.viewingAccountId, 'user-alex');
          expect(byId['secondary']!.viewingAccountId, 'user-sam');
        },
      );
    });
  });

  group('buildReviewSet through the real transport seam', () {
    test('fetchStack backed by ImmichClient.stack expands a Stack', () async {
      final transport = FakeTransport();
      final client = ImmichClient(
        baseUrl: Uri.parse('https://immich.example/api'),
        transport: transport,
      );
      transport.stubJson('/stacks/stack-1', {
        'id': 'stack-1',
        'primaryAssetId': 'asset-primary',
        'assets': [
          {
            'id': 'asset-primary',
            'ownerId': 'user-michal',
            'originalFileName': 'IMG_0001.jpg',
            'fileCreatedAt': '2020-06-01T12:00:00.000Z',
            'type': 'IMAGE',
          },
          {
            'id': 'asset-raw',
            'ownerId': 'user-michal',
            'originalFileName': 'IMG_0001.raw',
            'fileCreatedAt': '2020-06-01T12:00:01.000Z',
            'type': 'IMAGE',
          },
        ],
      });

      final assets = [_asset('asset-primary', stackId: 'stack-1')];

      final set = await buildReviewSet(
        assets,
        fetchStack: (asset) =>
            client.stack(apiKey: 'secret', stackId: asset.stackId!),
        viewingAccountId: (_) => 'user-michal',
      );

      expect(set.entries.map((e) => e.assetId), ['asset-primary', 'asset-raw']);
      expect(transport.lastRequest.path, '/stacks/stack-1');
    });
  });
}
