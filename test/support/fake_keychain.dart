import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

/// Stands in for the OS keychain in tests.
///
/// Stubs `flutter_secure_storage`'s method channel — the library's own seam —
/// rather than hiding the keychain behind an app-level abstraction, so the
/// production key store under test is the real one.
class FakeKeychain {
  FakeKeychain._();

  final Map<String, String> values = {};

  /// When set, every operation fails with this, as a keychain missing its
  /// entitlement or a Linux box with no Secret Service would.
  PlatformException? failure;

  static const _channel = MethodChannel(
    'plugins.it_nomads.com/flutter_secure_storage',
  );

  /// Installs the stub for the current test and removes it afterwards.
  static FakeKeychain install() {
    final keychain = FakeKeychain._();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(_channel, keychain._handle);
    addTearDown(
      () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(_channel, null),
    );
    return keychain;
  }

  Future<Object?> _handle(MethodCall call) async {
    if (failure case final failure?) throw failure;
    final args = (call.arguments as Map?)?.cast<String, Object?>() ?? {};
    final key = args['key'] as String?;
    switch (call.method) {
      case 'write':
        values[key!] = args['value']! as String;
        return null;
      case 'read':
        return values[key];
      case 'delete':
        values.remove(key);
        return null;
      case 'readAll':
        return values;
      case 'deleteAll':
        values.clear();
        return null;
      case 'containsKey':
        return values.containsKey(key);
      default:
        return null;
    }
  }
}
