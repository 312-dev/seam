// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

// ignore_for_file: depend_on_referenced_packages

import 'package:fluffychat/utils/haptics.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'chat_list_fakes.dart';

/// The haptic that builds while a firm press on a chat list row rises
/// towards its peek: `peekRamp` on the effect haptics channel
/// (`EffectHaptics.kt`) with the progress it starts from and the time left
/// at the current pressure, a continuous vibration whose strength follows
/// the progress. It is sent again when the time left moves, stopped by
/// `peekRampStop` the moment the progress stops rising, and ended by the
/// heavy haptic of the peek. The measured firm curve arms at 300 ms and
/// opens at about 864 ms.
void main() {
  late FakeChatListClient client;

  /// The calls of both channels, in order: `peekRamp` as a record of its
  /// arguments, `peekRampStop`, and each `HapticFeedback` type.
  late List<Object> calls;

  const heavy = 'heavyImpact';
  const longPress = 'longPress';
  const stop = 'peekRampStop';

  setUp(() async {
    client = await setUpFakeChatList('peek ramp haptic test');
    addFakeChat(
      client,
      '!imsg:x',
      'Harrison Young',
      partner: '@imessage_harrison:x',
      lastMessageTime: DateTime(2026, 1, 5),
    ).setMessages(['Are we still on?'], partner: '@imessage_harrison:x');
  });

  tearDown(() => tearDownFakeChatList(client));

  Future<void> pump(WidgetTester tester) async {
    await setUpFirmPress(tester);
    calls = [];
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'HapticFeedback.vibrate') {
        final type = call.arguments as String?;
        calls.add(type?.split('.').last ?? longPress);
      }
      return null;
    });
    messenger.setMockMethodCallHandler(
      const MethodChannel('chat.fluffy.fluffychat/haptics'),
      (call) async {
        final args = call.arguments;
        calls.add(
          call.method == 'peekRamp' && args is Map
              ? (
                  from: (args['from'] as num).toDouble(),
                  ms: args['durationMs'] as int,
                )
              : call.method,
        );
        return true;
      },
    );
    await pumpFakeChatList(tester, client);
  }

  List<({double from, int ms})> ramps() =>
      calls.whereType<({double from, int ms})>().toList();

  PressingFinger fingerOn(WidgetTester tester) =>
      PressingFinger(tester, tester.getCenter(find.text('Harrison Young')));

  testWidgets('arming starts a ramp from nothing for the time left, sent '
      'again as the pressure changes it, and the heavy peek ends it', (
    tester,
  ) async {
    await pump(tester);
    final finger = fingerOn(tester);
    await finger.play(firmCurve.sublist(0, 2));
    expect(calls, isEmpty);
    await finger.press(300, 190);
    // 190 opens in 0.86 s.
    expect(ramps().single.from, 0);
    expect(ramps().single.ms, inInclusiveRange(862, 866));
    await finger.play(firmCurve.sublist(3));
    final sent = ramps();
    expect(sent.length, inInclusiveRange(2, 4));
    // Each one starts where the progress has got to, so the strength only
    // rises.
    for (var i = 1; i < sent.length; i++) {
      expect(sent[i].from, greaterThan(sent[i - 1].from));
    }
    await finger.waitUntil(855);
    expect(calls.last, isNot(heavy));
    await finger.waitUntil(875);
    await tester.pumpAndSettle();
    expect(calls.sublist(calls.length - 2), [stop, heavy]);
    expect(calls.where((c) => c == heavy), hasLength(1));
    await finger.lift();
    expect(calls.last, heavy);
    await finishFakeChatList(tester, client);
  });

  testWidgets('the sensor\'s jitter, reported every frame, does not resend '
      'it', (tester) async {
    await pump(tester);
    final finger = fingerOn(tester);
    await finger.play([(0, 60), (150, 170), (300, 190)]);
    for (var ms = 316; ms <= 700; ms += 16) {
      await tester.sendEventToBinding(
        PointerMoveEvent(
          pointer: finger.pointer,
          position: finger.position,
          timeStamp: Duration(milliseconds: ms),
          pressure: (ms % 32 == 0 ? 191 : 189) / 255,
          pressureMin: 0,
        ),
      );
      await tester.pump(const Duration(milliseconds: 16));
    }
    expect(ramps(), hasLength(1));
    expect(calls, hasLength(1));
    await finger.lift();
    await finishFakeChatList(tester, client);
  });

  testWidgets('easing below 160 stops it at once, before the long press '
      'takes the drained touch', (tester) async {
    await pump(tester);
    final finger = fingerOn(tester);
    await finger.play(easedCurve.sublist(0, 4));
    expect(calls.last, isA<({double from, int ms})>());
    await finger.press(600, 120);
    expect(calls.last, stop);
    await finger.waitUntil(1500);
    await finger.lift();
    expect(calls.sublist(calls.indexOf(stop)), [stop, longPress]);
    await finishFakeChatList(tester, client);
  });

  testWidgets('moving past the slop stops it', (tester) async {
    await pump(tester);
    final finger = fingerOn(tester);
    await finger.play([(0, 60), (150, 190)]);
    expect(ramps(), hasLength(1));
    await finger.drag(const Offset(0, -60), pressure: 200);
    expect(calls.last, stop);
    await finger.waitUntil(2000);
    await finger.lift();
    expect(calls.last, stop);
    await finishFakeChatList(tester, client);
  });

  testWidgets('lifting stops it', (tester) async {
    await pump(tester);
    final finger = fingerOn(tester);
    await finger.play(firmCurve.sublist(0, 5));
    await finger.lift();
    expect(calls.sublist(calls.length - 2), [stop, longPress]);
    await finishFakeChatList(tester, client);
  });

  testWidgets('a cancel stops it', (tester) async {
    await pump(tester);
    final finger = fingerOn(tester);
    await finger.play(firmCurve.sublist(0, 5));
    await finger.cancel();
    await tester.pump(const Duration(seconds: 1));
    expect(calls.last, stop);
    await finishFakeChatList(tester, client);
  });

  testWidgets('a second finger stops it', (tester) async {
    await pump(tester);
    final finger = fingerOn(tester);
    await finger.play(firmCurve.sublist(0, 4));
    final other = await tester.startGesture(const Offset(400, 550));
    await tester.pump();
    expect(calls.last, stop);
    await other.up();
    await finger.lift();
    await finishFakeChatList(tester, client);
  });

  testWidgets('the row going away stops it', (tester) async {
    await pump(tester);
    final finger = fingerOn(tester);
    await finger.play(firmCurve.sublist(0, 4));
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 1));
    expect(calls.last, stop);
    await finger.lift();
    await finishFakeChatList(tester, client);
  });

  testWidgets('pressed again after easing, it ramps on from the progress '
      'left', (tester) async {
    await pump(tester);
    final finger = fingerOn(tester);
    await finger.play([(0, 60), (150, 190), (300, 150)]);
    expect(calls, [ramps().single, stop]);
    await finger.press(340, 200);
    final resumed = ramps().last;
    // 0.17 after 150 ms at 190, less 40 ms of draining.
    expect(resumed.from, closeTo(0.04, 0.01));
    expect(ramps(), hasLength(2));
    await finger.waitUntil(1100);
    await tester.pumpAndSettle();
    expect(calls.sublist(calls.length - 2), [stop, heavy]);
    await finger.lift();
    await finishFakeChatList(tester, client);
  });

  testWidgets('a tap, an ordinary long press and a scroll send none', (
    tester,
  ) async {
    await pump(tester);
    await tester.tap(find.text('Harrison Young'));
    await tester.pumpAndSettle();
    expect(ramps(), isEmpty);
    await finishFakeChatList(tester, client);

    await pump(tester);
    var finger = fingerOn(tester);
    await finger.play(normalCurve);
    await finger.waitUntil(1500);
    await finger.lift();
    expect(calls, [longPress]);

    calls.clear();
    finger = fingerOn(tester);
    await finger.play([(0, 60)]);
    await finger.drag(const Offset(0, -80), pressure: 120);
    await finger.lift();
    expect(calls, isEmpty);
    await finishFakeChatList(tester, client);
  });

  testWidgets('with the haptics setting off, nothing is sent', (tester) async {
    final haptics = Haptics.instance;
    Haptics.instance = Haptics(enabled: () => false);
    addTearDown(() => Haptics.instance = haptics);
    await pump(tester);
    final finger = fingerOn(tester);
    await finger.play(firmCurve);
    await finger.waitUntil(900);
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('chat-peek-card')), findsOneWidget);
    expect(calls, isEmpty);
    await finger.lift();
    await finishFakeChatList(tester, client);
  });
}
