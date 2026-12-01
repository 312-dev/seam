// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:convert';

import 'package:fluffychat/utils/media_load_watch.dart';
import 'package:http/http.dart' as http;
import 'package:matrix/matrix.dart';

/// The Matrix client's HTTP client, which keeps media downloads from going
/// out with an expired access token.
///
/// An account that asked for a refresh token gets access tokens that expire
/// (Synapse's default is 5 minutes). The SDK refreshes the token before each
/// sync, but downloads (pictures, thumbnails, videos, avatars, link preview
/// pictures) put whatever token the client holds in their header, and a
/// token that ran out while the app was in the background, or whose refresh
/// failed, gets them 401 M_UNKNOWN_TOKEN. So before a request to a media
/// endpoint this refreshes a token that expires within a minute, as the sync
/// loop does, and after a 401 M_UNKNOWN_TOKEN it refreshes once and sends
/// the request again with the new token. Both refreshes go through the
/// client's own soft logout handling, so one refresh serves every request
/// waiting for it and the sync loop. Other requests pass through untouched.
///
/// A media request that fails is logged as a warning with its status and
/// error code, so a device log shows why pictures do not load.
class MediaAuthHttpClient extends http.BaseClient {
  final http.Client _inner;

  /// The client whose token the requests carry, built after this.
  final Client Function() _client;

  MediaAuthHttpClient(this._inner, this._client);

  /// The kind of media request [url] is (`download`, `thumbnail` and so
  /// on), or null when it is not one.
  static String? mediaKind(Uri url) {
    final segments = url.pathSegments;
    final media = segments.indexOf('media');
    if (media < 1 || media + 1 >= segments.length) return null;
    final before = segments.sublist(0, media);
    final isMedia =
        (before.length == 1 && before.first == '_matrix') ||
        (before.length == 3 && before[0] == '_matrix' && before[1] == 'client');
    return isMedia ? segments[media + 1] : null;
  }

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    final kind = mediaKind(request.url);
    if (kind == null ||
        request is! http.Request ||
        !request.headers.containsKey('authorization')) {
      return _inner.send(request);
    }
    final client = _client();
    await MediaLoadWatch.during('token refresh', client.ensureNotSoftLoggedOut);
    final token = client.accessToken;
    var response = await _inner.send(_copy(request, token));
    if (response.statusCode < 400) return response;

    var body = await response.stream.toBytes();
    var errcode = _errcode(body);
    if (response.statusCode == 401 &&
        errcode == MatrixError.M_UNKNOWN_TOKEN.name &&
        // Without a refresh token there is nothing to refresh with.
        client.accessTokenExpiresAt != null) {
      Logs().w('Media $kind: 401 M_UNKNOWN_TOKEN, refreshing the token');
      // Unless another request already did, as many fail together.
      if (client.accessToken == token) {
        await MediaLoadWatch.during(
          'token refresh',
          () => client.ensureNotSoftLoggedOut(_always),
        );
      }
      final refreshed = client.accessToken;
      if (refreshed != null && refreshed != token) {
        response = await _inner.send(_copy(request, refreshed));
        if (response.statusCode < 400) return response;
        body = await response.stream.toBytes();
        errcode = _errcode(body);
      }
    }
    Logs().w(
      'Media $kind failed: HTTP ${response.statusCode}'
      '${errcode == null ? '' : ' $errcode'}',
    );
    return http.StreamedResponse(
      http.ByteStream.fromBytes(body),
      response.statusCode,
      contentLength: body.length,
      request: response.request,
      headers: response.headers,
      isRedirect: response.isRedirect,
      persistentConnection: response.persistentConnection,
      reasonPhrase: response.reasonPhrase,
    );
  }

  /// Long enough that `ensureNotSoftLoggedOut` refreshes any token that has
  /// an expiry.
  static const _always = Duration(days: 365 * 100);

  static http.Request _copy(http.Request request, String? token) {
    final copy = http.Request(request.method, request.url)
      ..headers.addAll(request.headers)
      ..followRedirects = request.followRedirects
      ..maxRedirects = request.maxRedirects
      ..persistentConnection = request.persistentConnection;
    if (token != null) copy.headers['authorization'] = 'Bearer $token';
    if (request.bodyBytes.isNotEmpty) copy.bodyBytes = request.bodyBytes;
    return copy;
  }

  /// The Matrix error code in [body], if it is a Matrix error.
  static String? _errcode(List<int> body) {
    try {
      final json = jsonDecode(utf8.decode(body));
      return json is Map ? json['errcode'] as String? : null;
    } catch (_) {
      return null;
    }
  }

  @override
  void close() => _inner.close();
}
