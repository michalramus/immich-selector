/// The project's single testing seam.
///
/// Every call to Immich is expressed as a [TransportRequest] and handed to a
/// [HttpTransport]. Production supplies a real HTTP implementation; tests supply
/// a fake that serves recorded responses and records what it was asked for, so
/// the outgoing contract is testable and not just the parsing of replies.
library;

/// A request about to be sent to Immich.
class TransportRequest {
  const TransportRequest({
    required this.method,
    required this.path,
    this.query = const {},
    this.headers = const {},
    this.jsonBody,
  });

  final String method;

  /// Path relative to the server's API root, with a leading slash.
  final String path;

  final Map<String, String> query;
  final Map<String, String> headers;

  /// Decoded JSON body, or null for requests without one.
  final Object? jsonBody;

  @override
  String toString() => '$method $path';
}

/// What Immich replied.
class TransportResponse {
  const TransportResponse({required this.statusCode, required this.body});

  final int statusCode;
  final String body;

  bool get isSuccess => statusCode >= 200 && statusCode < 300;
}

/// What Immich replied to a request expecting binary media rather than JSON.
///
/// A separate type from [TransportResponse] rather than a `body` that is
/// sometimes a String and sometimes bytes: media endpoints never carry JSON,
/// so there is nothing to decode and nothing worth sharing with the text path.
class TransportBytes {
  const TransportBytes({required this.statusCode, required this.bytes});

  final int statusCode;
  final List<int> bytes;

  bool get isSuccess => statusCode >= 200 && statusCode < 300;
}

/// Carries [TransportRequest]s to a server and returns its replies.
abstract interface class HttpTransport {
  Future<TransportResponse> send(TransportRequest request);

  /// Like [send], for endpoints that answer with a binary body — thumbnails
  /// and previews — rather than JSON.
  Future<TransportBytes> sendBytes(TransportRequest request);
}

/// Thrown by a [HttpTransport] when the server could not be reached at all.
///
/// Distinct from any reply the server makes, however unwelcome: this means no
/// conversation happened.
class TransportUnreachable implements Exception {
  const TransportUnreachable(this.cause);

  final Object cause;

  @override
  String toString() => 'TransportUnreachable: $cause';
}
