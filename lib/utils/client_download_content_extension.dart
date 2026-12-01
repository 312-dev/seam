// SPDX-FileCopyrightText: 2019-Present Christian Kußowski
// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:math' show min;
import 'dart:typed_data';
import 'dart:ui';

import 'package:fluffychat/utils/media_load_watch.dart';
import 'package:matrix/matrix.dart';

extension ClientDownloadContentExtension on Client {
  /// The key [downloadMxcCached] keeps [mxc] under in the file cache.
  Uri mxcCacheKey(
    Uri mxc, {
    num? width,
    num? height,
    bool isThumbnail = false,
    bool? animated,
    ThumbnailMethod? thumbnailMethod,
  }) => isThumbnail
      // To stay compatible with previous storeKeys:
      // ignore: deprecated_member_use
      ? mxc.getThumbnail(
          this,
          width: width,
          height: height,
          animated: animated,
          method: thumbnailMethod,
        )
      : mxc;

  Future<Uint8List> downloadMxcCached(
    Uri mxc, {
    num? width,
    num? height,
    bool isThumbnail = false,
    bool? animated,
    ThumbnailMethod? thumbnailMethod,
    bool rounded = false,
  }) async {
    final cacheKey = mxcCacheKey(
      mxc,
      width: width,
      height: height,
      isThumbnail: isThumbnail,
      animated: animated,
      thumbnailMethod: thumbnailMethod,
    );

    final cachedData = await MediaLoadWatch.during(
      'file cache read',
      () => database.getFile(cacheKey),
    );
    if (cachedData != null) return cachedData;

    final httpUri = await MediaLoadWatch.during(
      'media address',
      () => isThumbnail
          ? mxc.getThumbnailUri(
              this,
              width: width,
              height: height,
              animated: animated,
              method: thumbnailMethod,
            )
          : mxc.getDownloadUri(this),
    );

    final response = await httpClient.get(
      httpUri,
      headers: accessToken == null
          ? null
          : {'authorization': 'Bearer $accessToken'},
    );
    if (response.statusCode != 200) {
      try {
        unexpectedResponse(response, response.bodyBytes);
      } on MatrixException catch (e) {
        // unexpectedResponse builds the exception from the body alone; the
        // status lets MxcImage tell an answer that does not change (a 4xx
        // such as "cannot thumbnail") from one worth trying again.
        throw e..response = response;
      }
    }
    var imageData = response.bodyBytes;

    if (rounded) {
      imageData = await _convertToCircularImage(
        imageData,
        min(width ?? 64, height ?? 64).round(),
      );
    }

    await MediaLoadWatch.during(
      'file cache write',
      () => database.storeFile(cacheKey, imageData, 0),
    );

    return imageData;
  }
}

Future<Uint8List> _convertToCircularImage(
  Uint8List imageBytes,
  int size,
) async {
  final codec = await instantiateImageCodec(imageBytes);
  final frame = await codec.getNextFrame();
  final originalImage = frame.image;

  final recorder = PictureRecorder();
  final canvas = Canvas(recorder);

  final paint = Paint();
  final rect = Rect.fromLTWH(0, 0, size.toDouble(), size.toDouble());

  final clipPath = Path()
    ..addOval(
      Rect.fromCircle(center: Offset(size / 2, size / 2), radius: size / 2),
    );

  canvas.clipPath(clipPath);

  canvas.drawImageRect(
    originalImage,
    Rect.fromLTWH(
      0,
      0,
      originalImage.width.toDouble(),
      originalImage.height.toDouble(),
    ),
    rect,
    paint,
  );

  final picture = recorder.endRecording();
  final circularImage = await picture.toImage(size, size);

  final byteData = await circularImage.toByteData(format: ImageByteFormat.png);
  return byteData!.buffer.asUint8List();
}
