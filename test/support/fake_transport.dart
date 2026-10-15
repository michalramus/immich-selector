import 'dart:convert';

import 'package:immich_selector/core/immich/transport.dart';

/// A stand-in for a real Immich server.
///
/// Serves responses the test registers and records every request it was handed,
/// so a test can assert the outgoing contract — path, headers, query, body —
/// and not merely that a reply was parsed.
class FakeTransport implements HttpTransport {
  final List<TransportRequest> requests = [];
  final Map<String, List<TransportResponse>> _byPath = {};
  final Map<String, TransportBytes> _bytesByPath = {};
  Object? _unreachableCause;

  /// The requests that were sent, in order.
  TransportRequest get lastRequest => requests.last;

  /// Serve [json] with [statusCode] for every GET of [path].
  void stubJson(String path, Object json, {int statusCode = 200}) {
    _byPath[path] = [
      TransportResponse(statusCode: statusCode, body: jsonEncode(json)),
    ];
  }

  /// Serve each of [jsonList] in turn for successive GETs of [path] — the
  /// last entry then repeats for any further call. For a path that different
  /// callers (for example different Accounts) legitimately see differently.
  void stubJsonSequence(
    String path,
    List<Object> jsonList, {
    int statusCode = 200,
  }) {
    _byPath[path] = jsonList
        .map(
          (json) =>
              TransportResponse(statusCode: statusCode, body: jsonEncode(json)),
        )
        .toList();
  }

  /// Serve each of [responses] in turn for successive calls to [path], same
  /// draining rule as [stubJsonSequence] - the last entry then repeats. Lets
  /// a test mix statuses (e.g. a failing batch followed by per-id retries
  /// that succeed) that [stubJsonSequence]'s single `statusCode` can't.
  void stubResponses(String path, List<TransportResponse> responses) {
    _byPath[path] = List.of(responses);
  }

  /// Serve a raw [body] for [path], for testing unparseable replies.
  void stubRaw(String path, String body, {int statusCode = 200}) {
    _byPath[path] = [TransportResponse(statusCode: statusCode, body: body)];
  }

  /// Serve [statusCode] with an empty body for [path].
  void stubStatus(String path, int statusCode) {
    _byPath[path] = [TransportResponse(statusCode: statusCode, body: '')];
  }

  /// Serve raw [bytes] for a [sendBytes] GET of [path], such as a thumbnail.
  void stubBytes(String path, List<int> bytes, {int statusCode = 200}) {
    _bytesByPath[path] = TransportBytes(statusCode: statusCode, bytes: bytes);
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
    final queue = _byPath[request.path];
    if (queue == null || queue.isEmpty) {
      throw StateError(
        'FakeTransport has no stub for ${request.method} ${request.path}. '
        'Stubbed paths: ${_byPath.keys.join(', ')}',
      );
    }
    // Exhaust a sequence one response at a time; a single stub just repeats.
    return queue.length > 1 ? queue.removeAt(0) : queue.first;
  }

  @override
  Future<TransportBytes> sendBytes(TransportRequest request) async {
    requests.add(request);
    if (_unreachableCause case final cause?) {
      throw TransportUnreachable(cause);
    }
    final stubbed = _bytesByPath[request.path];
    if (stubbed == null) {
      throw StateError(
        'FakeTransport has no byte stub for ${request.method} '
        '${request.path}. Stubbed paths: ${_bytesByPath.keys.join(', ')}',
      );
    }
    return stubbed;
  }
}
