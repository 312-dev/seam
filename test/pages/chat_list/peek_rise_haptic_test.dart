// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

// ignore_for_file: depend_on_referenced_packages

import 'package:fluffychat/utils/haptics.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'chat_list_fakes.dart';

/// The haptic that builds while a firm press on a chat list row is armed:
/// `peekRise` on the effect haptics channel (`EffectHaptics.kt`) with the
/// time left to the peek, stopped by `peekRiseStop` the moment the touch is
/// no longer armed, and ended by the heavy haptic of the peek at 900 ms. The
/// figures are spelled out here: the firm curve arms at 300 ms, so 600 ms
/// are left.
void main() {
  late FakeChatListClient client;

  /// The calls of both channels, in order: `peekRise:<ms>`, `peekRiseStop`,
  /// and each `HapticFeedback` type.
  late List<String> calls;

  const heavy = 'heavyImpact';
  const longPress = 'longPress';
  const stop = 'peekRiseStop';

  setUp(() async {
    client = await setUpFakeChatList('peek rise haptic test');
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
        calls.add(
          call.method == 'peekRise'
              ? 'peekRise:${(call.arguments as Map)['durationMs']}'
              : call.method,
        );
        return true;
      },
    );
    await pumpFakeChatList(tester, client);
  }

  PressingFinger fingerOn(WidgetTester tester) =>
      PressingFinger(tester, tester.getCenter(find.text('Harrison Young')));

  testWidgets('arming starts one rise for the 600 ms left, which the heavy '
      'peek ends at 900 ms, with no tick at 800 ms', (tester) async {
    await pump(tester);
    final finger = fingerOn(tester);
    await finger.play(firmCurve.sublist(0, 2));
    expect(calls, isEmpty);
    await finger.press(300, 190);
    expect(calls, ['peekRise:600']);
    await finger.play(firmCurve.sublist(3));
    await finger.waitUntil(899);
    expect(calls, ['peekRise:600']);
    await finger.waitUntil(900);
    await tester.pumpAndSettle();
    expect(calls, ['peekRise:600', stop, heavy]);
    await finger.lift();
    expect(calls, ['peekRise:600', stop, heavy]);
    await finishFakeChatList(tester, client);
  });

  testWidgets('easing off stops it at once, before the long press it held '
      'back', (tester) async {
    await pump(tester);
    final finger = fingerOn(tester);
    await finger.play(easedCurve);
    expect(calls, ['peekRise:600', stop, longPress]);
    await finger.waitUntil(1500);
    await finger.lift();
    expect(calls, ['peekRise:600', stop, longPress]);
    await finishFakeChatList(tester, client);
  });

  testWidgets('moving past the slop stops it', (tester) async {
    await pump(tester);
    final finger = fingerOn(tester);
    await finger.play([(0, 60), (150, 180)]);
    expect(calls, ['peekRise:750']);
    await finger.drag(const Offset(0, -60), pressure: 200);
    expect(calls, ['peekRise:750', stop]);
    await finger.waitUntil(2000);
    await finger.lift();
    expect(calls, ['peekRise:750', stop]);
    await finishFakeChatList(tester, client);
  });

  testWidgets('lifting stops it', (tester) async {
    await pump(tester);
    final finger = fingerOn(tester);
    await finger.play(firmCurve.sublist(0, 5));
    await finger.lift();
    expect(calls, ['peekRise:600', stop, longPress]);
    await finishFakeChatList(tester, client);
  });

  testWidgets('a cancel stops it', (tester) async {
    await pump(tester);
    final finger = fingerOn(tester);
    await finger.play(firmCurve.sublist(0, 5));
    await finger.cancel();
    await tester.pump(const Duration(seconds: 1));
    expect(calls, ['peekRise:600', stop]);
    await finishFakeChatList(tester, client);
  });

  testWidgets('a second finger stops it', (tester) async {
    await pump(tester);
    final finger = fingerOn(tester);
    await finger.play(firmCurve.sublist(0, 4));
    final other = await tester.startGesture(const Offset(400, 550));
    await tester.pump();
    expect(calls.take(2), ['peekRise:600', stop]);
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
    expect(calls, ['peekRise:600', stop]);
    await finger.lift();
    await finishFakeChatList(tester, client);
  });

  testWidgets('armed again, a fresh rise for the time left', (tester) async {
    await pump(tester);
    final finger = fingerOn(tester);
    await finger.play([(0, 60), (150, 180), (300, 150), (340, 200)]);
    expect(calls, ['peekRise:750', stop, 'peekRise:560']);
    await finger.waitUntil(900);
    await tester.pumpAndSettle();
    expect(calls, ['peekRise:750', stop, 'peekRise:560', stop, heavy]);
    await finger.lift();
    await finishFakeChatList(tester, client);
  });

  testWidgets('a tap, an ordinary long press and a scroll start none', (
    tester,
  ) async {
    await pump(tester);
    await tester.tap(find.text('Harrison Young'));
    await tester.pumpAndSettle();
    expect(calls.where((c) => c.startsWith('peekRise')), isEmpty);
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
