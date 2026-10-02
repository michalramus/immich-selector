/// An Immich server's version, as reported by its version endpoint.
class ServerVersion implements Comparable<ServerVersion> {
  const ServerVersion(this.major, this.minor, this.patch);

  factory ServerVersion.fromJson(Map<String, Object?> json) => ServerVersion(
    json['major']! as int,
    json['minor']! as int,
    json['patch']! as int,
  );

  final int major;
  final int minor;
  final int patch;

  @override
  int compareTo(ServerVersion other) {
    if (major != other.major) return major.compareTo(other.major);
    if (minor != other.minor) return minor.compareTo(other.minor);
    return patch.compareTo(other.patch);
  }

  bool operator >=(ServerVersion other) => compareTo(other) >= 0;
  bool operator <(ServerVersion other) => compareTo(other) < 0;

  @override
  bool operator ==(Object other) =>
      other is ServerVersion &&
      other.major == major &&
      other.minor == minor &&
      other.patch == patch;

  @override
  int get hashCode => Object.hash(major, minor, patch);

  @override
  String toString() => '$major.$minor.$patch';
}
