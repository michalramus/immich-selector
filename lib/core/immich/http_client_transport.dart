import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;

import 'transport.dart';

/// The production [HttpTransport]: real HTTP against a real Immich server.
class HttpClientTransport implements HttpTransport {
  HttpClientTransport({required this.baseUrl, http.Client? client})
    : _client = client ?? http.Client();

  /// The server's API root, for example `https://immich.example/api`.
  final Uri baseUrl;
  final http.Client _client;

  @override
  Future<TransportResponse> send(TransportRequest request) async {
    final url = baseUrl.replace(
      path: '${baseUrl.path}${request.path}',
      queryParameters: request.query.isEmpty ? null : request.query,
    );

    final headers = {
      ...request.headers,
      if (request.jsonBody != null) 'content-type': 'application/json',
    };

    try {
      final response = await _client.send(
        http.Request(request.method, url)
          ..headers.addAll(headers)
          ..body = request.jsonBody == null ? '' : jsonEncode(request.jsonBody),
      );
      final body = await response.stream.bytesToString();
      return TransportResponse(statusCode: response.statusCode, body: body);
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
