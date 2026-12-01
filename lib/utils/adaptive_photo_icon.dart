// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';

/// The share of an adaptive icon's side that Android shows through its
/// mask: the middle two thirds, magnified to fill the icon.
const adaptiveVisibleFraction = 2 / 3;

/// A PNG of [photo] for an Android adaptive icon (a conversation shortcut:
/// the bubble, the share target) that frames it as the chat list does.
///
/// Android shows an adaptive icon's middle two thirds, magnified, so the
/// photo as it is would show cropped tighter than the chat list's circle,
/// which shows the whole square. The photo (centre-cropped to a square, as
/// an avatar is) is drawn into that middle two thirds, so a circular mask
/// shows exactly the circle of the photo the chat list shows. The ring
/// around it, which other masks may reveal, is the photo enlarged and
/// blurred rather than a bare band.
///
/// Null when [photo] is not an image.
Future<Uint8List?> renderAdaptivePhotoIcon(
  Uint8List photo, {
  int size = 216,
}) async {
  final ui.Image image;
  try {
    final codec = await ui.instantiateImageCodec(photo);
    image = (await codec.getNextFrame()).image;
    codec.dispose();
  } catch (_) {
    return null;
  }
  try {
    final side = size.toDouble();
    final squareSide = image.width < image.height ? image.width : image.height;
    final source = Rect.fromCenter(
      center: Offset(image.width / 2, image.height / 2),
      width: squareSide.toDouble(),
      height: squareSide.toDouble(),
    );
    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder);
    canvas.drawImageRect(
      image,
      source,
      Rect.fromLTWH(0, 0, side, side),
      Paint()
        ..filterQuality = FilterQuality.medium
        ..imageFilter = ui.ImageFilter.blur(
          sigmaX: side / 18,
          sigmaY: side / 18,
          tileMode: TileMode.mirror,
        ),
    );
    final inner = side * adaptiveVisibleFraction;
    canvas.drawImageRect(
      image,
      source,
      Rect.fromCenter(
        center: Offset(side / 2, side / 2),
        width: inner,
        height: inner,
      ),
      Paint()..filterQuality = FilterQuality.high,
    );
    final result = await recorder.endRecording().toImage(size, size);
    try {
      final bytes = await result.toByteData(format: ui.ImageByteFormat.png);
      return bytes?.buffer.asUint8List();
    } finally {
      result.dispose();
    }
  } finally {
    image.dispose();
  }
}
