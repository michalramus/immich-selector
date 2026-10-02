import 'dart:io';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';

/// Holds Account API keys in the OS keychain.
///
/// Keys never reach the database or any file this app writes.
class ApiKeyStore {
  ApiKeyStore({FlutterSecureStorage? storage})
    : _storage = storage ?? _platformStorage();

  static const _prefix = 'immich_api_key_';

  final FlutterSecureStorage _storage;

  /// macOS uses the legacy keychain deliberately.
  ///
  /// The data-protection keychain requires the Keychain Sharing entitlement,
  /// which requires a provisioning profile, which on a free Apple account
  /// pins the build to the machine that made it. This app shares keys with
  /// nothing, so that entitlement buys nothing and costs distribution.
  static FlutterSecureStorage _platformStorage() => Platform.isMacOS
      ? const FlutterSecureStorage(
          mOptions: MacOsOptions(usesDataProtectionKeychain: false),
        )
      : const FlutterSecureStorage();

  Future<void> write(String accountId, String apiKey) =>
      _storage.write(key: '$_prefix$accountId', value: apiKey);

  Future<String?> read(String accountId) =>
      _storage.read(key: '$_prefix$accountId');

  Future<void> delete(String accountId) =>
      _storage.delete(key: '$_prefix$accountId');
}
