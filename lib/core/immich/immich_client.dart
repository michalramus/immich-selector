import 'dart:convert';

import 'immich_failure.dart';
import 'immich_user.dart';
import 'server_version.dart';
import 'transport.dart';

/// Talks to one Immich server.
///
/// Every call goes through the injected [HttpTransport], which is the project's
/// single testing seam. Authentication is the `x-api-key` header: Immich has no
/// query-parameter form, so a key is never visible in a URL or a server log.
class ImmichClient {
  ImmichClient({required this.baseUrl, required this.transport});

  /// The oldest Immich this app will work against.
  ///
  /// Immich 3.2 replaced the search fields this app depends on. An older server
  /// ignores the new filter form instead of rejecting it, which would mean
  /// culling the wrong Assets, so the app refuses rather than guesses.
  static const minimumServerVersion = ServerVersion(3, 2, 0);

  static const _apiKeyHeader = 'x-api-key';

  final Uri baseUrl;

  /// The seam every call travels through.
  final HttpTransport transport;

  /// The server's version. Needs no API key.
  Future<ServerVersion> serverVersion() async {
    const request = TransportRequest(method: 'GET', path: '/server/version');
    final reply = await _getJson(request);
    return _shaped(request, reply, ServerVersion.fromJson);
  }

  /// Checks the server is new enough, throwing [ServerTooOld] if it is not.
  Future<ServerVersion> assertSupportedServer() async {
    final version = await serverVersion();
    if (version < minimumServerVersion) {
      throw ServerTooOld(found: version, minimum: minimumServerVersion);
    }
    return version;
  }

  /// The user that [apiKey] belongs to.
  ///
  /// Throws [ApiKeyRejected] if the server refuses the key.
  Future<ImmichUser> currentUser({required String apiKey}) async {
    final request = TransportRequest(
      method: 'GET',
      path: '/users/me',
      headers: {_apiKeyHeader: apiKey},
    );
    final reply = await _getJson(request);
    return _shaped(request, reply, ImmichUser.fromJson);
  }

  /// Parses a reply, reporting a reply of the wrong shape as a failure.
  ///
  /// A reverse proxy or a non-Immich host can answer 200 with perfectly valid
  /// JSON that means nothing here. That is the server's problem, not a crash.
  T _shaped<T>(
    TransportRequest request,
    _Reply reply,
    T Function(Map<String, Object?>) parse,
  ) {
    try {
      return parse(reply.json);
    } on TypeError {
      throw UnexpectedResponse(
        request: request.toString(),
        statusCode: reply.statusCode,
        body: jsonEncode(reply.json),
      );
    }
  }

  Future<_Reply> _getJson(TransportRequest request) async {
    final TransportResponse response;
    try {
      response = await transport.send(request);
    } on TransportUnreachable catch (e) {
      throw ServerUnreachable(e.cause);
    }

    if (response.statusCode == 401 || response.statusCode == 403) {
      throw const ApiKeyRejected();
    }
    if (!response.isSuccess) {
      throw UnexpectedResponse(
        request: request.toString(),
        statusCode: response.statusCode,
        body: response.body,
      );
    }

    final Object? decoded;
    try {
      decoded = jsonDecode(response.body);
    } on FormatException {
      throw UnexpectedResponse(
        request: request.toString(),
        statusCode: response.statusCode,
        body: response.body,
      );
    }
    if (decoded is! Map<String, Object?>) {
      throw UnexpectedResponse(
        request: request.toString(),
        statusCode: response.statusCode,
        body: response.body,
      );
    }
    return _Reply(statusCode: response.statusCode, json: decoded);
  }
}

/// A successful reply, decoded but not yet interpreted.
class _Reply {
  const _Reply({required this.statusCode, required this.json});

  final int statusCode;
  final Map<String, Object?> json;
}
