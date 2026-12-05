// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:convert';
import 'dart:typed_data';

import 'package:http/http.dart' as http;
import 'package:matrix/matrix.dart';

/// The SDK's fake homeserver with link previews and media added, answering
/// them the way Synapse does. Everything else goes to [FakeMatrixApi].
class LinkPreviewServer extends http.BaseClient {
  final _api = FakeMatrixApi();

  /// `preview_url` answers by the link asked about. Other links go to
  /// [FakeMatrixApi], which has no preview for them.
  final previews = <String, Map<String, Object?>>{};

  /// Files by media ID, served by `download`.
  final files = <String, Uint8List>{};

  /// Thumbnails by media ID. A thumbnail of a file without one gets the
  /// 400 Synapse gives for a file it could not thumbnail, as for an ICO.
  final thumbnails = <String, Uint8List>{};

  /// Every media request in order, as `thumbnail <id>` or `download <id>`.
  final mediaRequests = <String>[];

  /// A status every request for a media ID gets instead, as a server that
  /// is busy (500) or rate limiting (429) answers.
  final failures = <String, int>{};

  void reset() {
    previews.clear();
    files.clear();
    thumbnails.clear();
    mediaRequests.clear();
    failures.clear();
  }

  static final _mediaPath = RegExp(
    r'/media/(thumbnail|download)/[^/]+/([^/]+)$',
  );

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    final media = _mediaPath.firstMatch(request.url.path);
    if (media != null) {
      final kind = media.group(1)!;
      final id = media.group(2)!;
      mediaRequests.add('$kind $id');
      final failure = failures[id];
      if (failure != null) {
        return _json(request, failure, {
          'errcode': failure == 429 ? 'M_LIMIT_EXCEEDED' : 'M_UNKNOWN',
          'error': 'Try again later',
        });
      }
      final bytes = (kind == 'thumbnail' ? thumbnails : files)[id];
      if (bytes != null) return _response(request, 200, bytes);
      return kind == 'thumbnail'
          ? _json(request, 400, {
              'errcode': 'M_UNKNOWN',
              'error': 'Cannot find any thumbnails for the requested media',
            })
          : _json(request, 404, {
              'errcode': 'M_NOT_FOUND',
              'error': 'Not found',
            });
    }
    if (request.url.path.endsWith('/media/preview_url')) {
      final answer = previews[request.url.queryParameters['url']];
      if (answer != null) return _json(request, 200, answer);
    }
    return _api.send(request);
  }

  static http.StreamedResponse _json(
    http.BaseRequest request,
    int status,
    Object body,
  ) => _response(
    request,
    status,
    utf8.encode(jsonEncode(body)),
    contentType: 'application/json',
  );

  static http.StreamedResponse _response(
    http.BaseRequest request,
    int status,
    List<int> bytes, {
    String contentType = 'application/octet-stream',
  }) => http.StreamedResponse(
    Stream.value(bytes),
    status,
    contentLength: bytes.length,
    request: request,
    headers: {'content-type': contentType},
  );
}

/// A one-pixel PNG that decodes (its checksums are right).
final onePixelPng = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR4nGOQ97/xHwAEHQJG'
  'OJWcdgAAAABJRU5ErkJggg==',
);

/// A [size] by [size] favicon in the classic ICO layout most sites still
/// serve as `/favicon.ico`: one 32-bit BMP and its AND mask. [argb] gives
/// each pixel's colour, top row first; the default is a solid blue.
///
/// At 16 pixels it is 1150 bytes, the size of the favicons found in
/// Synapse's URL cache.
Uint8List faviconIco({int size = 16, int Function(int x, int y)? argb}) {
  final colour = argb ?? (_, _) => 0xFF1F4FD8;
  // Each mask row is one bit a pixel, padded to 32 bits.
  final maskRow = (size + 31) ~/ 32 * 4;
  final bitmapBytes = 40 + size * size * 4 + maskRow * size;
  final data = ByteData(6 + 16 + bitmapBytes);
  var offset = 0;
  void u8(int value) => data.setUint8(offset++, value);
  void u16(int value) {
    data.setUint16(offset, value, Endian.little);
    offset += 2;
  }

  void u32(int value) {
    data.setUint32(offset, value, Endian.little);
    offset += 4;
  }

  // ICONDIR: an icon file with one image.
  u16(0);
  u16(1);
  u16(1);
  // ICONDIRENTRY.
  u8(size);
  u8(size);
  u8(0);
  u8(0);
  u16(1);
  u16(32);
  u32(bitmapBytes);
  u32(22);
  // BITMAPINFOHEADER, whose height counts the image and its mask.
  u32(40);
  u32(size);
  u32(size * 2);
  u16(1);
  u16(32);
  u32(0);
  u32(bitmapBytes - 40);
  u32(0);
  u32(0);
  u32(0);
  u32(0);
  // The pixels as BGRA, bottom row first. The mask after them stays zero,
  // so the alpha channel decides what shows.
  for (var y = size - 1; y >= 0; y--) {
    for (var x = 0; x < size; x++) {
      final argbValue = colour(x, y);
      u8(argbValue & 0xFF);
      u8(argbValue >> 8 & 0xFF);
      u8(argbValue >> 16 & 0xFF);
      u8(argbValue >> 24 & 0xFF);
    }
  }
  return data.buffer.asUint8List();
}
