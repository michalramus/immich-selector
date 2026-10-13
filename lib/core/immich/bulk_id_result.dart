/// One Asset's outcome in a bulk-by-id Immich response — currently only
/// `DELETE /albums/{id}/assets` (see [ImmichClient.removeAssetsFromAlbum]).
///
/// Unlike a bulk delete, Immich reports this per id in the response itself,
/// so there is no batch-vs-individual-retry ambiguity to resolve here: a
/// failure already names which id it was and why.
class ImmichBulkIdResult {
  const ImmichBulkIdResult({
    required this.id,
    required this.success,
    this.error,
    this.errorMessage,
  });

  factory ImmichBulkIdResult.fromJson(Map<String, Object?> json) =>
      ImmichBulkIdResult(
        id: json['id']! as String,
        success: json['success']! as bool,
        error: json['error'] as String?,
        errorMessage: json['errorMessage'] as String?,
      );

  final String id;
  final bool success;

  /// Immich's error code - `duplicate`/`no_permission`/`not_found`/
  /// `unknown`/`validation` - carried as-is rather than an enum, since
  /// nothing here branches on a particular value, only shows it.
  final String? error;
  final String? errorMessage;

  @override
  bool operator ==(Object other) =>
      other is ImmichBulkIdResult &&
      other.id == id &&
      other.success == success &&
      other.error == error &&
      other.errorMessage == errorMessage;

  @override
  int get hashCode => Object.hash(id, success, error, errorMessage);
}
