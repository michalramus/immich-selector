import '../../core/immich/immich_failure.dart';

/// Why adding or using an Account did not work.
///
/// Immich answers 401 both to a key that was never valid and to one since
/// revoked, so the client cannot tell them apart. This layer can: a key being
/// rejected while being added is invalid, and a key rejected for an Account
/// that was already validated has been revoked.
sealed class AccountFailure implements Exception {
  const AccountFailure();

  String get message;

  @override
  String toString() => '$runtimeType: $message';
}

/// The key pasted while adding an Account was refused.
final class InvalidApiKey extends AccountFailure {
  const InvalidApiKey();

  @override
  String get message =>
      'Immich refused this API key. Check you copied all of it, and that it '
      'has not been deleted in Immich.';
}

/// A key that used to work has stopped working.
final class RevokedApiKey extends AccountFailure {
  const RevokedApiKey(this.accountLabel);

  final String accountLabel;

  @override
  String get message =>
      'The API key for $accountLabel no longer works. It was probably '
      'deleted in Immich. Remove the Account and add it again with a new key.';
}

/// The server URL cannot be understood.
final class InvalidServerUrl extends AccountFailure {
  const InvalidServerUrl(this.entered);

  final String entered;

  @override
  String get message => entered.trim().isEmpty
      ? 'Enter your Immich server address first.'
      : '"$entered" is not an address this app can use. Something like '
            'immich.example.com, or https://example.com/immich.';
}

/// No server has been configured yet.
final class NoServerConfigured extends AccountFailure {
  const NoServerConfigured();

  @override
  String get message => 'Set your Immich server URL first.';
}

/// The OS keychain would not store or return a key.
///
/// Without it an Account cannot act, so the Account is not kept either: an
/// Account the app cannot authenticate as is worse than no Account at all.
final class KeychainUnavailable extends AccountFailure {
  const KeychainUnavailable(this.cause);

  final Object cause;

  @override
  String get message =>
      'Your system keychain would not store the API key, so the Account was '
      'not added. On Linux a Secret Service such as gnome-keyring or KeePassXC '
      'must be running.';
}

/// Something the server or network did, passed through unchanged.
final class ServerProblem extends AccountFailure {
  const ServerProblem(this.failure);

  final ImmichFailure failure;

  @override
  String get message => failure.message;
}
