/// An Immich user whose API key this app holds, letting it act as that user.
///
/// An Account can delete only the Assets it Owns, which is why the app holds
/// several of them.
class Account {
  const Account({
    required this.id,
    required this.name,
    required this.email,
    required this.addedAt,
    this.label,
  });

  /// The Immich user id. Also what an Asset's Owner is matched against.
  final String id;

  /// The name Immich reports for this user.
  final String name;

  final String email;

  /// A name the Reviewer gave this Account, if they renamed it.
  final String? label;

  final DateTime addedAt;

  /// What to call this Account: the Reviewer's label wins.
  String get displayName => label ?? name;

  @override
  bool operator ==(Object other) =>
      other is Account &&
      other.id == id &&
      other.name == name &&
      other.email == email &&
      other.label == label &&
      other.addedAt == addedAt;

  @override
  int get hashCode => Object.hash(id, name, email, label, addedAt);

  @override
  String toString() => 'Account($displayName <$email>)';
}
