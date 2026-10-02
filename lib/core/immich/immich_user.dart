/// An Immich user, as the server describes the holder of an API key.
class ImmichUser {
  const ImmichUser({required this.id, required this.name, required this.email});

  factory ImmichUser.fromJson(Map<String, Object?> json) => ImmichUser(
    id: json['id']! as String,
    name: json['name']! as String,
    email: json['email']! as String,
  );

  final String id;
  final String name;
  final String email;

  @override
  bool operator ==(Object other) =>
      other is ImmichUser &&
      other.id == id &&
      other.name == name &&
      other.email == email;

  @override
  int get hashCode => Object.hash(id, name, email);
}
