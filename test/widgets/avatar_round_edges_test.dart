// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:ui' as ui;

import 'package:fluffychat/widgets/avatar.dart';
import 'package:fluffychat/widgets/circle_baked_image.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'render_pixels.dart';

/// The alpha of the pixel at [x], [y] of [image].
Future<int> alphaAt(WidgetTester tester, ui.Image image, int x, int y) async {
  final data = await tester.runAsync(
    () => image.toByteData(format: ui.ImageByteFormat.rawRgba),
  );
  return data!.getUint8((y * image.width + x) * 4 + 3);
}

Widget app(Widget child) => MaterialApp(
  home: Scaffold(body: Center(child: child)),
);

void main() {
  final inAvatar = find.descendant(
    of: find.byType(Avatar),
    matching: find.byType(ClipPath),
  );

  testWidgets('a round letter avatar is not clipped', (tester) async {
    await tester.pumpWidget(app(const Avatar(name: 'Emil Abel')));
    expect(inAvatar, findsNothing);
  });

  testWidgets('a round photo avatar draws a picture already cut round', (
    tester,
  ) async {
    final photo = await solidPng(tester, const Color(0xFF2F6DB5));
    await tester.pumpWidget(app(Avatar(name: 'Emil Abel', photo: photo)));
    await settleImages(tester, done: () => hasPicture(tester));

    expect(inAvatar, findsNothing);
    final raw = tester.widget<RawImage>(
      find.descendant(of: find.byType(Avatar), matching: find.byType(RawImage)),
    );
    final image = raw.image!;
    final px = (Avatar.defaultSize * tester.view.devicePixelRatio).round();
    expect(image.width, px);
    expect(image.height, px);
    // Transparent outside the circle, opaque inside it.
    expect(await alphaAt(tester, image, 0, 0), 0);
    expect(await alphaAt(tester, image, px ~/ 2, px ~/ 2), 255);
  });

  testWidgets('an avatar with rounded corners keeps its clip', (tester) async {
    await tester.pumpWidget(
      app(
        Avatar(
          name: 'A space',
          borderRadius: BorderRadius.circular(11),
          shapeBorder: RoundedSuperellipseBorder(
            borderRadius: BorderRadius.circular(11),
          ),
        ),
      ),
    );
    expect(
      tester
          .widgetList<ClipPath>(inAvatar)
          .where((clip) => clip.clipBehavior != Clip.none),
      hasLength(1),
    );
  });

  testWidgets('the cache holds one picture of the drawn size per photo', (
    tester,
  ) async {
    // Portrait photos: decoded to fill the avatar, each is taller than it.
    final photos = [
      for (var i = 0; i < 100; i++)
        await solidPng(
          tester,
          Color(0xFF000000 | (i * 2654435761 & 0xFFFFFF)),
          width: 300,
          height: 400,
        ),
    ];
    final cache = PaintingBinding.instance.imageCache;
    cache.clear();
    cache.clearLiveImages();
    await tester.pumpWidget(
      app(
        SingleChildScrollView(
          child: Wrap(
            children: [
              for (final photo in photos)
                Avatar(name: 'Emil Abel', photo: photo, size: 32),
            ],
          ),
        ),
      ),
    );
    await settleImages(tester, done: () => cache.currentSize == 100);
    final px = (32 * tester.view.devicePixelRatio).round();
    final bytes = cache.currentSizeBytes;
    // Printed for the before and after comparison in the change's notes.
    debugPrint('avatar image cache: ${cache.currentSize} images, $bytes bytes');
    expect(cache.currentSize, 100);
    expect(bytes, 100 * px * px * 4);
  });

  testWidgets('a zoom cuts the picture again and lets the old cut go', (
    tester,
  ) async {
    addTearDown(tester.view.reset);
    tester.view.devicePixelRatio = 3;
    final photo = await solidPng(tester, const Color(0xFF2F6DB5));
    final cache = PaintingBinding.instance.imageCache;
    cache.clear();
    cache.clearLiveImages();
    CircleBakedImage cut(int px) =>
        CircleBakedImage(photo, pixelSize: px, backdrop: Colors.white);
    ui.Image shown() => tester
        .widget<RawImage>(
          find.descendant(
            of: find.byType(Avatar),
            matching: find.byType(RawImage),
          ),
        )
        .image!;

    final avatarImage = find.descendant(
      of: find.byType(Avatar),
      matching: find.byType(RawImage),
    );
    await tester.pumpWidget(app(Avatar(name: 'Emil Abel', photo: photo)));
    await settleImages(
      tester,
      done: () => tester.widget<RawImage>(avatarImage).image != null,
    );
    expect(shown().width, 144);
    expect(cache.containsKey(cut(144)), isTrue);

    // A desktop zoom to 150 % on a screen at 100 %, or a window moved to
    // another screen: the device pixel ratio the avatar is laid out at.
    tester.view.devicePixelRatio = 1.5;
    await tester.pump();
    // The old cut stays up while the new one is made.
    expect(shown().width, 144);
    await settleImages(tester, done: () => shown().width == 72);
    expect(shown().width, 72);
    expect(cache.containsKey(cut(72)), isTrue);
    expect(cache.containsKey(cut(144)), isFalse);
    expect(cache.currentSize, 1);
  });
}
