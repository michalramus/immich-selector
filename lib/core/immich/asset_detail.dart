/// The fuller per-Asset detail `GET /assets/{id}` returns, beyond what a
/// search/Album/Stack result carries in [ImmichAsset] (#10) - full EXIF,
/// GPS/location, file size and original path, and recognised people.
///
/// Which Album(s) hold this Asset is a separate call - see
/// [ImmichClient.albumsContaining] - since `AssetResponseDto` carries no such
/// field.
class ImmichAssetDetail {
  const ImmichAssetDetail({
    required this.originalPath,
    required this.people,
    this.width,
    this.height,
    this.fileSizeInByte,
    this.iso,
    this.fNumber,
    this.exposureTime,
    this.focalLength,
    this.lensModel,
    this.latitude,
    this.longitude,
    this.city,
    this.state,
    this.country,
  });

  factory ImmichAssetDetail.fromJson(Map<String, Object?> json) {
    final exif = json['exifInfo'] as Map<String, Object?>?;
    final people = (json['people'] as List<Object?>?)
            ?.cast<Map<String, Object?>>()
            .map((person) => person['name']! as String)
            .toList() ??
        const [];
    return ImmichAssetDetail(
      originalPath: json['originalPath']! as String,
      people: people,
      width: json['width'] as int?,
      height: json['height'] as int?,
      fileSizeInByte: exif?['fileSizeInByte'] as int?,
      iso: exif?['iso'] as int?,
      fNumber: (exif?['fNumber'] as num?)?.toDouble(),
      exposureTime: exif?['exposureTime'] as String?,
      focalLength: (exif?['focalLength'] as num?)?.toDouble(),
      lensModel: exif?['lensModel'] as String?,
      latitude: (exif?['latitude'] as num?)?.toDouble(),
      longitude: (exif?['longitude'] as num?)?.toDouble(),
      city: exif?['city'] as String?,
      state: exif?['state'] as String?,
      country: exif?['country'] as String?,
    );
  }

  /// The original, full-resolution file's path on the server - never a path
  /// on this machine.
  final String originalPath;

  /// Recognised people's display names, in whatever order Immich returned
  /// them.
  final List<String> people;

  final int? width;
  final int? height;

  final int? fileSizeInByte;

  final int? iso;
  final double? fNumber;

  /// Already formatted by Immich, e.g. `"1/125"` - never parsed further.
  final String? exposureTime;

  final double? focalLength;
  final String? lensModel;

  final double? latitude;
  final double? longitude;

  final String? city;
  final String? state;
  final String? country;

  bool get hasGps => latitude != null && longitude != null;

  /// `"City, State, Country"`, omitting whichever of the three Immich has
  /// not - null only when it has none of them.
  String? get locationLabel {
    final parts = [city, state, country].whereType<String>().toList();
    return parts.isEmpty ? null : parts.join(', ');
  }

  @override
  bool operator ==(Object other) =>
      other is ImmichAssetDetail &&
      other.originalPath == originalPath &&
      _listEquals(other.people, people) &&
      other.width == width &&
      other.height == height &&
      other.fileSizeInByte == fileSizeInByte &&
      other.iso == iso &&
      other.fNumber == fNumber &&
      other.exposureTime == exposureTime &&
      other.focalLength == focalLength &&
      other.lensModel == lensModel &&
      other.latitude == latitude &&
      other.longitude == longitude &&
      other.city == city &&
      other.state == state &&
      other.country == country;

  @override
  int get hashCode => Object.hash(
        originalPath,
        Object.hashAll(people),
        width,
        height,
        fileSizeInByte,
        iso,
        fNumber,
        exposureTime,
        focalLength,
        lensModel,
        latitude,
        longitude,
        city,
        state,
        country,
      );
}

bool _listEquals(List<Object?> a, List<Object?> b) {
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}
