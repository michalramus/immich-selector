import 'dart:convert';

import 'album.dart';
import 'asset_detail.dart';
import 'bulk_id_result.dart';
import 'immich_failure.dart';
import 'immich_user.dart';
import 'search.dart';
import 'server_version.dart';
import 'stack.dart';
import 'transport.dart';

/// Which rendition of an Asset's media to fetch.
///
/// Matches Immich's `size` query values on the thumbnail endpoint. Full
/// resolution for zoom past 100% is a separate endpoint — see
/// [ImmichClient.originalBytes].
enum ThumbnailSize {
  thumbnail,
  preview;

  String get _queryValue => switch (this) {
    ThumbnailSize.thumbnail => 'thumbnail',
    ThumbnailSize.preview => 'preview',
  };
}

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
    final reply = await _getJsonObject(request);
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
    final reply = await _getJsonObject(request);
    return _shaped(request, reply, ImmichUser.fromJson);
  }

  /// Every Album [apiKey]'s holder can see — owned or shared with them.
  ///
  /// Metadata only: no Assets, and no per-Owner breakdown. See [albumDetail].
  Future<List<ImmichAlbumSummary>> albums({required String apiKey}) async {
    final request = TransportRequest(
      method: 'GET',
      path: '/albums',
      headers: {_apiKeyHeader: apiKey},
    );
    final reply = await _getJsonArray(request);
    return _shapedList(request, reply, ImmichAlbumSummary.fromJson);
  }

  /// One Album's metadata and, if it is shared, its per-Owner breakdown.
  ///
  /// Carries no Assets - `GET /albums/{id}` never has, despite once
  /// appearing to. Use [searchAlbumAssets] for those.
  Future<ImmichAlbumDetail> albumDetail({
    required String apiKey,
    required String albumId,
  }) async {
    final request = TransportRequest(
      method: 'GET',
      path: '/albums/$albumId',
      headers: {_apiKeyHeader: apiKey},
    );
    final reply = await _getJsonObject(request);
    return _shaped(request, reply, ImmichAlbumDetail.fromJson);
  }

  /// One page of an Album's Assets, via Immich's current `filter`+`cursor`
  /// metadata search rather than the deprecated `albumIds`/`page` fields.
  ///
  /// Pass the previous call's [ImmichSearchPage.nextCursor] back as [cursor]
  /// to keep paging; a null `nextCursor` means the last page was this one.
  Future<ImmichSearchPage> searchAlbumAssets({
    required String apiKey,
    required String albumId,
    String? cursor,
  }) async {
    final request = TransportRequest(
      method: 'POST',
      path: '/search/metadata',
      headers: {_apiKeyHeader: apiKey},
      jsonBody: {
        'filter': {
          'albumIds': {
            'any': [albumId],
          },
        },
        'cursor': ?cursor,
      },
    );
    final reply = await _getJsonObject(request);
    return _shaped(request, reply, ImmichSearchPage.fromJson);
  }

  /// One page of a structured-filter metadata search - the Timeline Query
  /// Source's read path, as [searchAlbumAssets] is the Album Source's.
  ///
  /// Pass the previous call's [ImmichSearchPage.nextCursor] back as [cursor]
  /// to keep paging; a null `nextCursor` means the last page was this one.
  Future<ImmichSearchPage> searchAssets({
    required String apiKey,
    required ImmichAssetFilter filter,
    String? cursor,
  }) async {
    final request = TransportRequest(
      method: 'POST',
      path: '/search/metadata',
      headers: {_apiKeyHeader: apiKey},
      jsonBody: {'filter': filter.toFilterJson(), 'cursor': ?cursor},
    );
    final reply = await _getJsonObject(request);
    return _shaped(request, reply, ImmichSearchPage.fromJson);
  }

  /// The total match count [filter] would find, with no Assets fetched.
  ///
  /// `SearchAssetResponseDto.total` - what [searchAssets]'s own response
  /// carries - has been deprecated since Immich v3.0; `/search/statistics`
  /// is the current, purpose-built endpoint for a count alone, so a preview
  /// shown before a Review Session starts goes through this instead.
  Future<int> searchStatistics({
    required String apiKey,
    required ImmichAssetFilter filter,
  }) async {
    final request = TransportRequest(
      method: 'POST',
      path: '/search/statistics',
      headers: {_apiKeyHeader: apiKey},
      jsonBody: {'filter': filter.toFilterJson()},
    );
    final reply = await _getJsonObject(request);
    return _shaped(request, reply, (json) => json['total']! as int);
  }

  /// One Asset's full detail - EXIF, GPS, file size, original path and
  /// recognised people (#10) - beyond what a search/Album/Stack result
  /// carries. See [albumsContaining] for which Album(s) hold it.
  Future<ImmichAssetDetail> assetDetail({
    required String apiKey,
    required String assetId,
  }) async {
    final request = TransportRequest(
      method: 'GET',
      path: '/assets/$assetId',
      headers: {_apiKeyHeader: apiKey},
    );
    final reply = await _getJsonObject(request);
    return _shaped(request, reply, ImmichAssetDetail.fromJson);
  }

  /// Every Album [assetId] belongs to, visible to [apiKey]'s holder.
  ///
  /// `AssetResponseDto` carries no such field; this is the one Immich
  /// endpoint that answers "which Albums is this Asset in" (#10).
  Future<List<ImmichAlbumSummary>> albumsContaining({
    required String apiKey,
    required String assetId,
  }) async {
    final request = TransportRequest(
      method: 'GET',
      path: '/albums',
      query: {'assetId': assetId},
      headers: {_apiKeyHeader: apiKey},
    );
    final reply = await _getJsonArray(request);
    return _shapedList(request, reply, ImmichAlbumSummary.fromJson);
  }

  /// A Stack's full membership. See [ImmichStack].
  Future<ImmichStack> stack({
    required String apiKey,
    required String stackId,
  }) async {
    final request = TransportRequest(
      method: 'GET',
      path: '/stacks/$stackId',
      headers: {_apiKeyHeader: apiKey},
    );
    final reply = await _getJsonObject(request);
    return _shaped(request, reply, ImmichStack.fromJson);
  }

  /// The raw bytes of one Asset's thumbnail or preview image.
  Future<List<int>> thumbnailBytes({
    required String apiKey,
    required String assetId,
    required ThumbnailSize size,
  }) async {
    final request = TransportRequest(
      method: 'GET',
      path: '/assets/$assetId/thumbnail',
      query: {'size': size._queryValue},
      headers: {_apiKeyHeader: apiKey},
    );

    final TransportBytes response;
    try {
      response = await transport.sendBytes(request);
    } on TransportUnreachable catch (e) {
      throw ServerUnreachable(e.cause);
    }
    _checkStatus(
      request,
      response.statusCode,
      () => '<${response.bytes.length} bytes>',
    );
    return response.bytes;
  }

  /// The raw bytes of one Asset's original, full-resolution file — fetched
  /// only once the Reviewer zooms past 100% (ADR: media and caching).
  Future<List<int>> originalBytes({
    required String apiKey,
    required String assetId,
  }) async {
    final request = TransportRequest(
      method: 'GET',
      path: '/assets/$assetId/original',
      headers: {_apiKeyHeader: apiKey},
    );

    final TransportBytes response;
    try {
      response = await transport.sendBytes(request);
    } on TransportUnreachable catch (e) {
      throw ServerUnreachable(e.cause);
    }
    _checkStatus(
      request,
      response.statusCode,
      () => '<${response.bytes.length} bytes>',
    );
    return response.bytes;
  }

  /// Moves [assetIds] to Trash, fanned out one call per Owner by the caller
  /// (ADR-0002) - this method itself only ever acts as whichever Owner
  /// [apiKey] belongs to, since Immich refuses to delete an Asset the key
  /// holder doesn't own.
  ///
  /// [force] permanently deletes instead of trashing; Execute (ADR-0002,
  /// the main spec's "Out of Scope: Permanent deletion") never passes it -
  /// it exists only so this method mirrors what the endpoint can do, not
  /// because anything in this app calls it that way.
  ///
  /// Immich answers 204 with an empty body, so unlike every other call in
  /// this client there is no JSON to decode on success.
  Future<void> deleteAssets({
    required String apiKey,
    required List<String> assetIds,
    bool force = false,
  }) async {
    final request = TransportRequest(
      method: 'DELETE',
      path: '/assets',
      headers: {_apiKeyHeader: apiKey},
      jsonBody: {'ids': assetIds, if (force) 'force': force},
    );

    final TransportResponse response;
    try {
      response = await transport.send(request);
    } on TransportUnreachable catch (e) {
      throw ServerUnreachable(e.cause);
    }
    _checkStatus(request, response.statusCode, () => response.body);
  }

  /// Detaches [assetIds] from Album [albumId] - the files stay in their
  /// Owners' libraries; see [deleteAssets] for the destructive counterpart.
  ///
  /// Unlike [deleteAssets], Immich reports success or failure per Asset in
  /// the response body itself, so a caller never needs a batch-then-retry
  /// fallback for this one - a [ImmichBulkIdResult.error] already names
  /// which Asset and why.
  Future<List<ImmichBulkIdResult>> removeAssetsFromAlbum({
    required String apiKey,
    required String albumId,
    required List<String> assetIds,
  }) async {
    final request = TransportRequest(
      method: 'DELETE',
      path: '/albums/$albumId/assets',
      headers: {_apiKeyHeader: apiKey},
      jsonBody: {'ids': assetIds},
    );
    final reply = await _getJsonArray(request);
    return _shapedList(request, reply, ImmichBulkIdResult.fromJson);
  }

  /// The URL to open directly in a video player for [assetId]'s playback.
  ///
  /// Unlike [thumbnailBytes]/[originalBytes], this is never fetched through
  /// [transport]: media_kit's mpv backend makes its own HTTP range requests
  /// against it, so the Reviewer can seek a large original without this app
  /// buffering the whole file first (#6).
  Uri videoPlaybackUrl(String assetId) =>
      baseUrl.replace(path: '${baseUrl.path}/assets/$assetId/video/playback');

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
    } on FormatException {
      // A field of the right JSON type but the wrong content - e.g. a date
      // string DateTime.parse rejects - is the same "unusable reply" case
      // as a TypeError, just thrown differently by dart:core's parsers.
      throw UnexpectedResponse(
        request: request.toString(),
        statusCode: reply.statusCode,
        body: jsonEncode(reply.json),
      );
    }
  }

  /// [_shaped], for a reply whose top level is a JSON array of objects.
  List<T> _shapedList<T>(
    TransportRequest request,
    _ReplyList reply,
    T Function(Map<String, Object?>) parse,
  ) {
    try {
      return reply.json.cast<Map<String, Object?>>().map(parse).toList();
    } on TypeError {
      throw UnexpectedResponse(
        request: request.toString(),
        statusCode: reply.statusCode,
        body: jsonEncode(reply.json),
      );
    } on FormatException {
      throw UnexpectedResponse(
        request: request.toString(),
        statusCode: reply.statusCode,
        body: jsonEncode(reply.json),
      );
    }
  }

  /// Throws the [ImmichFailure] a status code implies, if any.
  ///
  /// Shared between the JSON and binary fetch paths, which diverge only in
  /// how they describe an unreadable body back to the Reviewer.
  void _checkStatus(
    TransportRequest request,
    int statusCode,
    String Function() describeBody,
  ) {
    if (statusCode == 401 || statusCode == 403) {
      throw const ApiKeyRejected();
    }
    if (statusCode < 200 || statusCode >= 300) {
      throw UnexpectedResponse(
        request: request.toString(),
        statusCode: statusCode,
        body: describeBody(),
      );
    }
  }

  Future<(int statusCode, Object? decoded)> _getJson(
    TransportRequest request,
  ) async {
    final TransportResponse response;
    try {
      response = await transport.send(request);
    } on TransportUnreachable catch (e) {
      throw ServerUnreachable(e.cause);
    }

    _checkStatus(request, response.statusCode, () => response.body);

    try {
      return (response.statusCode, jsonDecode(response.body));
    } on FormatException {
      throw UnexpectedResponse(
        request: request.toString(),
        statusCode: response.statusCode,
        body: response.body,
      );
    }
  }

  Future<_Reply> _getJsonObject(TransportRequest request) async {
    final (statusCode, decoded) = await _getJson(request);
    if (decoded is! Map<String, Object?>) {
      throw UnexpectedResponse(
        request: request.toString(),
        statusCode: statusCode,
        body: jsonEncode(decoded),
      );
    }
    return _Reply(statusCode: statusCode, json: decoded);
  }

  Future<_ReplyList> _getJsonArray(TransportRequest request) async {
    final (statusCode, decoded) = await _getJson(request);
    if (decoded is! List<Object?>) {
      throw UnexpectedResponse(
        request: request.toString(),
        statusCode: statusCode,
        body: jsonEncode(decoded),
      );
    }
    return _ReplyList(statusCode: statusCode, json: decoded);
  }
}

/// A successful reply, decoded but not yet interpreted.
class _Reply {
  const _Reply({required this.statusCode, required this.json});

  final int statusCode;
  final Map<String, Object?> json;
}

/// [_Reply], for a top-level JSON array.
class _ReplyList {
  const _ReplyList({required this.statusCode, required this.json});

  final int statusCode;
  final List<Object?> json;
}
