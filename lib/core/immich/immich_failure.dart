import 'server_version.dart';

/// Something went wrong talking to Immich.
///
/// The cases are deliberately distinct, because the Reviewer needs to tell an
/// unreachable server from a rejected key from a server too old to use.
sealed class ImmichFailure implements Exception {
  const ImmichFailure();

  /// A message fit to show the Reviewer.
  String get message;

  @override
  String toString() => '$runtimeType: $message';
}

/// The server could not be reached: wrong URL, no network, nothing listening.
final class ServerUnreachable extends ImmichFailure {
  const ServerUnreachable(this.cause);

  final Object cause;

  @override
  String get message =>
      'Could not reach the server. Check the URL and that Immich is running.';
}

/// The server answered, but refused the API key.
///
/// The client cannot tell a key that was never valid from one that has since
/// been revoked — Immich answers 401 to both. The Accounts layer makes that
/// distinction, because only it knows whether the key ever worked.
final class ApiKeyRejected extends ImmichFailure {
  const ApiKeyRejected();

  @override
  String get message => 'The server rejected this API key.';
}

/// The server is older than the API this app depends on.
final class ServerTooOld extends ImmichFailure {
  const ServerTooOld({required this.found, required this.minimum});

  final ServerVersion found;
  final ServerVersion minimum;

  @override
  String get message =>
      'This Immich server is version $found. Immich $minimum or newer is '
      'required, because older servers silently ignore the search filters this '
      'app relies on.';
}

/// The server answered with something unusable.
final class UnexpectedResponse extends ImmichFailure {
  const UnexpectedResponse({
    required this.request,
    required this.statusCode,
    required this.body,
  });

  final String request;
  final int statusCode;
  final String body;

  @override
  String get message =>
      'The server answered $statusCode to $request, which this app cannot read.';
}
