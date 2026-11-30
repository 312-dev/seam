// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

// ignore_for_file: depend_on_referenced_packages

// Renders the press circle of a chat list row, frame by frame at 30 fps in
// the dark theme on a phone-sized window, to PNG files under
// build/peek_press_circle/<scene>/: "tap", a light tap that opens the chat;
// "hold", the measured firm press held until the peek opens; "ease", eased
// off at 600 ms so that the long press takes the touch once the progress has
// drained; and the same at two pressures, "hold-light" (186 of 255, just
// over the arming level, about 1.24 s) and "hold-hard" (218, 0.45 s from
// arming), "ease-light" (190, eased off for good) and "ease-hard" (218,
// eased off, then pressed on again from what was left):
//
//   flutter test test/mockups/peek_press_circle_test.dart
//   ffmpeg -framerate 30 -i build/peek_press_circle/hold/%04d.png \
//     -c:v libx264 -pix_fmt yuv420p hold.mp4

import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../pages/chat_list/chat_list_fakes.dart';

const _frame = Duration(microseconds: 33333);

/// Pressure, of 255, at ms after touch-down, for each scene above. The tap
/// is down for four frames, the rest for 48.
const _scenes = {
  'tap': [(0, 60), (100, 80)],
  'hold': [(0, 60), (150, 170), (300, 190), (450, 210), (600, 218), (800, 205)],
  'ease': [(0, 60), (150, 170), (300, 190), (450, 200), (580, 200), (620, 120)],
  'hold-light': [(0, 60), (150, 170), (300, 186)],
  'hold-hard': [(0, 60), (150, 180), (250, 218)],
  'ease-light': [(0, 60), (150, 170), (300, 190), (680, 190), (720, 120)],
  'ease-hard': [
    (0, 60),
    (150, 180),
    (250, 218),
    (430, 218),
    (470, 120),
    (530, 120),
    (570, 218),
  ],
};

double _pressureAt(List<(int, int)> curve, double ms) {
  for (var i = 1; i < curve.length; i++) {
    final (t0, p0) = curve[i - 1];
    final (t1, p1) = curve[i];
    if (ms <= t1) {
      return p0 + (p1 - p0) * ((ms - t0) / (t1 - t0)).clamp(0.0, 1.0);
    }
  }
  return curve.last.$2.toDouble();
}

void main() {
  late FakeChatListClient client;

  setUpAll(() async {
    final loader = FontLoader('GoogleSansFlex');
    for (final weight in ['Regular', 'Medium']) {
      final file = File(
        'assets/fonts/google_sans_flex/GoogleSansFlex-$weight.ttf',
      );
      loader.addFont(
        Future.value(ByteData.sublistView(file.readAsBytesSync())),
      );
    }
    await loader.load();
  });

  setUp(() async {
    client = await setUpFakeChatList('peek press circle');
    addFakeChat(
      client,
      '!squad:x',
      'Squad Goals',
      lastMessageTime: DateTime(2026, 1, 6),
    ).setMessages(['Harrison: Yeah you have to come']);
    addFakeChat(
      client,
      '!parla:x',
      'Parla Hoelter',
      partner: '@parla:x',
      lastMessageTime: DateTime(2026, 1, 5),
    ).setMessages([
      'We will be watching the masterpiece that is Howl\'s Moving Castle tonight',
    ], partner: '@parla:x');
    addFakeChat(
      client,
      '!gray:x',
      'Gray Adams',
      partner: '@gray:x',
      lastMessageTime: DateTime(2026, 1, 4),
    ).setMessages(['Video 0:47']);
  });

  tearDown(() => tearDownFakeChatList(client));

  for (final MapEntry(key: scene, value: curve) in _scenes.entries) {
    testWidgets('peek press circle, $scene', (tester) async {
      final out = Directory('build/peek_press_circle/$scene')
        ..createSync(recursive: true);
      for (final file in out.listSync()) {
        file.deleteSync();
      }
      tester.view.physicalSize = const Size(412 * 2, 915 * 2);
      tester.view.devicePixelRatio = 2;
      addTearDown(tester.view.reset);
      await setUpFirmPress(tester);
      await pumpFakeChatList(tester, client, brightness: Brightness.dark);

      var frameCount = 0;
      Future<void> capture() async {
        final element = find.byType(MaterialApp).evaluate().first;
        await tester.runAsync(() async {
          final image = await captureImage(element);
          final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
          File(
            '${out.path}/${(frameCount++).toString().padLeft(4, '0')}.png',
          ).writeAsBytesSync(bytes!.buffer.asUint8List());
          image.dispose();
        });
      }

      final at =
          tester.getCenter(find.text('Parla Hoelter')) + const Offset(80, 12);
      // A still moment before the finger goes down.
      for (var i = 0; i < 9; i++) {
        await tester.pump(_frame);
        await capture();
      }
      var ms = 0.0;
      await tester.sendEventToBinding(
        PointerDownEvent(
          pointer: 7,
          position: at,
          pressure: curve.first.$2 / 255,
          pressureMin: 0,
        ),
      );
      for (var i = 0; i < (scene == 'tap' ? 4 : 48); i++) {
        await tester.pump(_frame);
        ms += _frame.inMicroseconds / 1000;
        await tester.sendEventToBinding(
          PointerMoveEvent(
            pointer: 7,
            position: at,
            timeStamp: Duration(microseconds: (ms * 1000).round()),
            pressure: _pressureAt(curve, ms) / 255,
            pressureMin: 0,
          ),
        );
        await capture();
      }
      await tester.sendEventToBinding(
        PointerUpEvent(
          pointer: 7,
          position: at,
          timeStamp: Duration(microseconds: (ms * 1000).round()),
        ),
      );
      for (var i = 0; i < (scene == 'tap' ? 24 : 12); i++) {
        await tester.pump(_frame);
        await capture();
      }
      await finishFakeChatList(tester, client);
    });
  }
}
