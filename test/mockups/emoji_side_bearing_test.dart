// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

// Measures how far the host's colour emoji font draws a few faces in from
// the left and right of their glyph boxes at 80sp, a big emoji's size, to
// a quarter of a dp, and prints it. MessageContent's _emojiSideBearing
// holds these numbers for 😂, per platform font; run this on a host with
// another platform's font to add it.
//
//   flutter test test/mockups/emoji_side_bearing_test.dart

import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

/// The host's colour emoji font, if it has one this test knows.
final (String, File)? _font = [
  ('Segoe UI Emoji', File(r'C:\Windows\Fonts\seguiemj.ttf')),
  ('Apple Color Emoji', File('/System/Library/Fonts/Apple Color Emoji.ttc')),
  (
    'Noto Color Emoji',
    File('/usr/share/fonts/truetype/noto/NotoColorEmoji.ttf'),
  ),
].where((font) => font.$2.existsSync()).firstOrNull;

void main() {
  setUpAll(() async {
    final font = _font;
    if (font == null) return;
    await (FontLoader('MeasuredEmoji')..addFont(
          Future.value(ByteData.sublistView(font.$2.readAsBytesSync())),
        ))
        .load();
  });

  for (final glyph in ['😂', '😀', '🙂', '😱']) {
    testWidgets('side bearing of $glyph', skip: _font == null, (tester) async {
      const size = 80.0;
      const scale = 4;
      const margin = 20.0;
      final painter = TextPainter(
        text: TextSpan(
          text: glyph,
          style: const TextStyle(fontFamily: 'MeasuredEmoji', fontSize: size),
        ),
        textDirection: TextDirection.ltr,
      )..layout();
      final width = ((painter.width + 2 * margin) * scale).ceil();
      final height = ((painter.height + 2 * margin) * scale).ceil();
      final (left, right) = (await tester.runAsync(() async {
        final recorder = ui.PictureRecorder();
        painter.paint(
          Canvas(recorder)..scale(scale.toDouble()),
          const Offset(margin, margin),
        );
        final image = await recorder.endRecording().toImage(width, height);
        final data = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
        image.dispose();
        final rgba = data!.buffer.asUint8List();
        var first = width, last = -1;
        for (var y = 0; y < height; y++) {
          for (var x = 0; x < width; x++) {
            if (rgba[(y * width + x) * 4 + 3] <= 24) continue;
            if (x < first) first = x;
            if (x > last) last = x;
          }
        }
        return (
          first / scale - margin,
          painter.width - ((last + 1) / scale - margin),
        );
      }))!;
      // ignore: avoid_print
      print(
        '${_font!.$1} $glyph at ${size.toStringAsFixed(0)}sp: box '
        '${painter.width.toStringAsFixed(2)} wide, drawn '
        '${left.toStringAsFixed(2)} in from the left and '
        '${right.toStringAsFixed(2)} in from the right',
      );
      expect(left, greaterThanOrEqualTo(0));
      expect(right, greaterThanOrEqualTo(0));
    });
  }
}
