// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:fluffychat/utils/adaptive_photo_icon.dart';
import 'package:flutter/painting.dart';
import 'package:flutter_test/flutter_test.dart';

/// A [width] x [height] PNG: green left half, red right half, and a
/// 2 pixel black frame.
Future<Uint8List> _photo(int width, int height) async {
  final recorder = ui.PictureRecorder();
  final canvas = Canvas(recorder);
  canvas.drawRect(
    Rect.fromLTWH(0, 0, width / 2, height.toDouble()),
    Paint()..color = const Color(0xFF00FF00),
  );
  canvas.drawRect(
    Rect.fromLTWH(width / 2, 0, width / 2, height.toDouble()),
    Paint()..color = const Color(0xFFFF0000),
  );
  canvas.drawRect(
    Rect.fromLTWH(1, 1, width - 2.0, height - 2.0),
    Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2
      ..color = const Color(0xFF000000),
  );
  final image = await recorder.endRecording().toImage(width, height);
  final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
  image.dispose();
  return bytes!.buffer.asUint8List();
}

Future<Color> Function(int x, int y) _pixels(ui.Image image, ByteData rgba) =>
    (x, y) async {
      final i = (y * image.width + x) * 4;
      return Color.fromARGB(
        rgba.getUint8(i + 3),
        rgba.getUint8(i),
        rgba.getUint8(i + 1),
        rgba.getUint8(i + 2),
      );
    };

void main() {
  testWidgets('the visible circle shows the whole photo, as the chat list', (
    tester,
  ) async {
    await tester.runAsync(() async {
      final png = await renderAdaptivePhotoIcon(await _photo(90, 90));
      final codec = await ui.instantiateImageCodec(png!);
      final image = (await codec.getNextFrame()).image;
      expect(image.width, 216);
      final at = _pixels(image, (await image.toByteData())!);

      // The photo fills the middle two thirds: x 36 to 180 of 216.
      expect((await at(60, 108)).g, greaterThan(0.8));
      expect((await at(60, 108)).r, lessThan(0.2));
      expect((await at(156, 108)).r, greaterThan(0.8));
      // Its black frame is the very edge of that square, and the ring
      // outside it is the photo blurred, not the frame and not bare.
      expect((await at(37, 108)).g, lessThan(0.3));
      final ring = await at(10, 108);
      expect(ring.a, 1.0);
      expect(ring.g, greaterThan(ring.r));
      expect(adaptiveVisibleFraction, closeTo(144 / 216, 1e-9));
    });
  });

  testWidgets('a wide photo is centre cropped to a square like an avatar', (
    tester,
  ) async {
    await tester.runAsync(() async {
      final png = await renderAdaptivePhotoIcon(await _photo(180, 90));
      final codec = await ui.instantiateImageCodec(png!);
      final image = (await codec.getNextFrame()).image;
      final at = _pixels(image, (await image.toByteData())!);
      // The cropped square still has a green half and a red half, and
      // none of the frame, which lay outside the crop on the sides.
      expect((await at(40, 108)).g, greaterThan(0.8));
      expect((await at(176, 108)).r, greaterThan(0.8));
    });
  });

  test('something that is not an image has no icon', () async {
    expect(await renderAdaptivePhotoIcon(Uint8List.fromList([1, 2, 3])), isNull);
  });
}
