import 'dart:convert';

import 'package:immich_selector/core/immich/transport.dart';

/// A stand-in for a real Immich server.
///
/// Serves responses the test registers and records every request it was handed,
/// so a test can assert the outgoing contract — path, headers, query, body —
/// and not merely that a reply was parsed.
class FakeTransport implements HttpTransport {
  final List<TransportRequest> requests = [];
  final Map<String, TransportResponse> _byPath = {};
  Object? _unreachableCause;

  /// The requests that were sent, in order.
  TransportRequest get lastRequest => requests.last;

  /// Serve [json] with [statusCode] for GETs of [path].
  void stubJson(
    String path,
    Object json, {
    int statusCode = 200,
  }) {
    _byPath[path] = TransportResponse(
      statusCode: statusCode,
      body: jsonEncode(json),
    );
  }

  /// Serve a raw [body] for [path], for testing unparseable replies.
  void stubRaw(String path, String body, {int statusCode = 200}) {
    _byPath[path] = TransportResponse(statusCode: statusCode, body: body);
  }

  /// Serve [statusCode] with an empty body for [path].
  void stubStatus(String path, int statusCode) {
    _byPath[path] = TransportResponse(statusCode: statusCode, body: '');
  }

  /// Make every request fail as though the server were not there.
  void stubUnreachable([Object cause = 'connection refused']) {
    _unreachableCause = cause;
  }

  @override
  Future<TransportResponse> send(TransportRequest request) async {
    requests.add(request);
    if (_unreachableCause case final cause?) {
      throw TransportUnreachable(cause);
    }
    final stubbed = _byPath[request.path];
    if (stubbed == null) {
      throw StateError(
        'FakeTransport has no stub for ${request.method} ${request.path}. '
        'Stubbed paths: ${_byPath.keys.join(', ')}',
      );
    }
    return stubbed;
  }
}
