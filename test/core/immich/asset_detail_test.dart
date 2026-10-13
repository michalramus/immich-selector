import 'package:flutter_test/flutter_test.dart';
import 'package:immich_selector/core/immich/asset_detail.dart';

void main() {
  group('ImmichAssetDetail.fromJson', () {
    test('reads full EXIF, GPS, file size and people', () {
      final detail = ImmichAssetDetail.fromJson({
        'originalPath': '/photos/2024/IMG_0001.jpg',
        'width': 4032,
        'height': 3024,
        'people': [
          {'id': 'person-1', 'name': 'Alex'},
          {'id': 'person-2', 'name': 'Sam'},
        ],
        'exifInfo': {
          'fileSizeInByte': 5242880,
          'iso': 400,
          'fNumber': 2.8,
          'exposureTime': '1/125',
          'focalLength': 35.0,
          'lensModel': 'RF35mm F1.8',
          'latitude': 51.5,
          'longitude': -0.12,
          'city': 'London',
          'state': null,
          'country': 'United Kingdom',
        },
      });

      expect(detail.originalPath, '/photos/2024/IMG_0001.jpg');
      expect(detail.width, 4032);
      expect(detail.height, 3024);
      expect(detail.people, ['Alex', 'Sam']);
      expect(detail.fileSizeInByte, 5242880);
      expect(detail.iso, 400);
      expect(detail.fNumber, 2.8);
      expect(detail.exposureTime, '1/125');
      expect(detail.focalLength, 35.0);
      expect(detail.lensModel, 'RF35mm F1.8');
      expect(detail.latitude, 51.5);
      expect(detail.longitude, -0.12);
      expect(detail.hasGps, isTrue);
      expect(detail.locationLabel, 'London, United Kingdom');
    });

    test('tolerates a missing exifInfo and no recognised people', () {
      final detail = ImmichAssetDetail.fromJson({
        'originalPath': '/photos/2024/IMG_0002.jpg',
        'width': null,
        'height': null,
      });

      expect(detail.fileSizeInByte, isNull);
      expect(detail.iso, isNull);
      expect(detail.people, isEmpty);
      expect(detail.hasGps, isFalse);
      expect(detail.locationLabel, isNull);
    });
  });
}
