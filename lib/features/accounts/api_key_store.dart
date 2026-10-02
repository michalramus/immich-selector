import 'package:flutter_secure_storage/flutter_secure_storage.dart';

/// Holds Account API keys in the OS keychain.
///
/// Keys never reach the database or any file this app writes. On Linux this
/// needs a Secret Service implementation at runtime; see the README.
class ApiKeyStore {
  ApiKeyStore({FlutterSecureStorage? storage})
    : _storage = storage ?? const FlutterSecureStorage();

  static const _prefix = 'immich_api_key_';

  final FlutterSecureStorage _storage;

  Future<void> write(String accountId, String apiKey) =>
      _storage.write(key: '$_prefix$accountId', value: apiKey);

  Future<String?> read(String accountId) =>
      _storage.read(key: '$_prefix$accountId');

  Future<void> delete(String accountId) =>
      _storage.delete(key: '$_prefix$accountId');
}
