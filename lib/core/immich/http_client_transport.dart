import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;

import 'transport.dart';

/// The production [HttpTransport]: real HTTP against a real Immich server.
class HttpClientTransport implements HttpTransport {
  HttpClientTransport({
    required this.baseUrl,
    http.Client? client,
    this.timeout = const Duration(seconds: 30),
  }) : _client = client ?? http.Client();

  /// The server's API root, for example `https://immich.example/api`.
  final Uri baseUrl;

  /// How long to wait before treating silence as unreachable.
  ///
  /// A host that completes the handshake and then says nothing — a firewall
  /// dropping packets, a hung reverse proxy — would otherwise leave the app
  /// waiting with its buttons disabled and no way out.
  final Duration timeout;

  final http.Client _client;

  @override
  Future<TransportResponse> send(TransportRequest request) async {
    final response = await _readResponse(
      request,
      (streamed) => streamed.stream.bytesToString().timeout(timeout),
    );
    return TransportResponse(
      statusCode: response.statusCode,
      body: response.body,
    );
  }

  @override
  Future<TransportBytes> sendBytes(TransportRequest request) async {
    final response = await _readResponse(
      request,
      (streamed) => streamed.stream.toBytes().timeout(timeout),
    );
    return TransportBytes(
      statusCode: response.statusCode,
      bytes: response.body,
    );
  }

  /// Sends [request] and reads its body with [readBody], folding every way
  /// the attempt can fail — connecting, or reading — into one
  /// [TransportUnreachable].
  Future<_RawResponse<T>> _readResponse<T>(
    TransportRequest request,
    Future<T> Function(http.StreamedResponse) readBody,
  ) async {
    final url = baseUrl.replace(
      path: '${baseUrl.path}${request.path}',
      queryParameters: request.query.isEmpty ? null : request.query,
    );

    final headers = {
      ...request.headers,
      if (request.jsonBody != null) 'content-type': 'application/json',
    };

    final outgoing = http.Request(request.method, url)..headers.addAll(headers);
    // Only set a body when there is one: http's setter stamps a text/plain
    // content-type on anything assigned, which some proxies reject on a GET.
    if (request.jsonBody != null) {
      outgoing.body = jsonEncode(request.jsonBody);
    }

    try {
      final streamed = await _client.send(outgoing).timeout(timeout);
      final body = await readBody(streamed);
      return _RawResponse(statusCode: streamed.statusCode, body: body);
    } on TimeoutException catch (e) {
      throw TransportUnreachable(e);
    } on SocketException catch (e) {
      throw TransportUnreachable(e);
    } on HttpException catch (e) {
      throw TransportUnreachable(e);
    } on HandshakeException catch (e) {
      throw TransportUnreachable(e);
    } on http.ClientException catch (e) {
      throw TransportUnreachable(e);
    }
  }

  void close() => _client.close();
}

/// A response with its body already read, before it is shaped into a
/// [TransportResponse] or [TransportBytes].
class _RawResponse<T> {
  const _RawResponse({required this.statusCode, required this.body});

  final int statusCode;
  final T body;
}
