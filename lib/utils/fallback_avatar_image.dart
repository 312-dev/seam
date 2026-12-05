// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:fluffychat/utils/string_color.dart';
import 'package:fluffychat/widgets/avatar.dart';
import 'package:material_ui/material_ui.dart';

/// A PNG of the placeholder [Avatar] draws for [name] when a chat has no
/// picture: its initials, or an icon for a bare phone number, on the
/// name's colour. For places outside the app that need an image, such as
/// the conversation shortcuts in Android's share sheet, which otherwise show
/// an empty grey circle.
///
/// The image is a full square, as an Android adaptive icon expects: the
/// system masks it to its own shape and may crop the outer sixth on each
/// side, so the initials stay inside the middle two thirds. A phone number's
/// icon spans [glyphFill] of the side, centred on its shape: pass
/// [adaptiveGlyphFill] for an adaptive icon.
Future<Uint8List?> renderFallbackAvatar(
  String name, {
  int size = 216,
  double glyphFill = fallbackGlyphFill,
}) async {
  final letters = Avatar.calcFallbackLetters(name);
  final colors = letters.avatarColors;
  final icon = Avatar.numberIcon(name);
  final dimension = size.toDouble();

  final recorder = ui.PictureRecorder();
  final canvas = Canvas(recorder);
  canvas.drawRect(
    Rect.fromLTWH(0, 0, dimension, dimension),
    Paint()..color = colors.fill,
  );
  if (icon != null) {
    await _paintGlyph(canvas, icon, colors.onFill, dimension, glyphFill);
  } else {
    final painter = TextPainter(
      textDirection: TextDirection.ltr,
      textAlign: TextAlign.center,
      text: TextSpan(
        text: letters,
        style: TextStyle(
          // Painted outside the widget tree, so the app font is named.
          fontFamily: 'GoogleSansFlex',
          fontWeight: FontWeight.bold,
          fontSize: dimension / 3.75,
          color: colors.onFill,
        ),
      ),
    )..layout(maxWidth: dimension);
    painter.paint(
      canvas,
      Offset(
        (dimension - painter.width) / 2,
        (dimension - painter.height) / 2,
      ),
    );
    painter.dispose();
  }
  final image = await recorder.endRecording().toImage(size, size);
  try {
    final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
    return bytes?.buffer.asUint8List();
  } finally {
    image.dispose();
  }
}

/// How much of the avatar's side a glyph's drawn shape (not its font box)
/// spans when the whole image is shown as a circle, as in a notification or
/// on a car display.
const fallbackGlyphFill = 0.58;

/// The same for an Android adaptive icon (a conversation shortcut: the
/// bubble, the share target), which shows only the middle two thirds of the
/// image, magnified. The shape then spans 0.6 of that circle, as a person's
/// shoulders need room at its edge.
const adaptiveGlyphFill = 0.40;

/// Paints [icon] centred on [canvas] ([dimension] square) with its ink,
/// the pixels it really draws, spanning [fallbackGlyphFill] of the side. An
/// icon's font box has uneven padding, so placing the box centres the shape
/// badly; the shape is measured and placed instead.
Future<void> _paintGlyph(
  Canvas canvas,
  IconData icon,
  Color color,
  double dimension,
  double fill,
) async {
  // Drawn large, so scaling it down stays sharp.
  final em = dimension * 2;
  final painter = TextPainter(
    textDirection: TextDirection.ltr,
    text: TextSpan(
      text: String.fromCharCode(icon.codePoint),
      style: TextStyle(
        fontFamily: icon.fontFamily,
        package: icon.fontPackage,
        fontSize: em,
        color: color,
      ),
    ),
  )..layout();
  final width = painter.width.ceil();
  final height = painter.height.ceil();
  final recorder = ui.PictureRecorder();
  painter.paint(Canvas(recorder), Offset.zero);
  painter.dispose();
  final glyph = await recorder.endRecording().toImage(width, height);
  try {
    final pixels = await glyph.toByteData(format: ui.ImageByteFormat.rawRgba);
    final ink = pixels == null ? null : _inkBounds(pixels, width, height);
    if (ink == null) return;
    final scale = dimension * fill / math.max(ink.width, ink.height);
    final target = Rect.fromCenter(
      center: Offset(dimension / 2, dimension / 2),
      width: ink.width * scale,
      height: ink.height * scale,
    );
    canvas.drawImageRect(
      glyph,
      ink,
      target,
      Paint()..filterQuality = FilterQuality.high,
    );
  } finally {
    glyph.dispose();
  }
}

/// The smallest rectangle holding every pixel of [rgba] that is not nearly
/// transparent, or null for an empty image.
Rect? _inkBounds(ByteData rgba, int width, int height) {
  var minX = width, maxX = -1, minY = height, maxY = -1;
  for (var y = 0; y < height; y++) {
    for (var x = 0; x < width; x++) {
      if (rgba.getUint8((y * width + x) * 4 + 3) < 24) continue;
      if (x < minX) minX = x;
      if (x > maxX) maxX = x;
      if (y < minY) minY = y;
      if (y > maxY) maxY = y;
    }
  }
  if (maxX < 0) return null;
  return Rect.fromLTRB(
    minX.toDouble(),
    minY.toDouble(),
    maxX + 1.0,
    maxY + 1.0,
  );
}
