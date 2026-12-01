// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

// ignore_for_file: depend_on_referenced_packages

import 'package:fluffychat/pages/chat_list/chat_list_item.dart';
import 'package:fluffychat/pages/chat_list/chat_list_selection.dart';
import 'package:fluffychat/widgets/firm_press_circle.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'chat_list_fakes.dart';

/// How fast a firm press on a chat list row opens its peek: the harder it is
/// pressed, the sooner. The figures are spelled out here rather than read
/// from the code under test: a touch arms at 170 of 255 within 400 ms; from
/// then on it opens in 1.3 s at the release level (160) and in 0.45 s at
/// 218, the hardest press measured, with the speed rising as the square of
/// how far the pressure lies between the two; below 160 the progress drains
/// in 0.3 s.
void main() {
  late FakeChatListClient client;

  final card = find.byKey(const ValueKey('chat-peek-card'));

  setUp(() async {
    client = await setUpFakeChatList('peek pressure speed test');
    addFakeChat(
      client,
      '!imsg:x',
      'Harrison Young',
      partner: '@imessage_harrison:x',
      lastMessageTime: DateTime(2026, 1, 5),
    ).setMessages(['Are we still on?'], partner: '@imessage_harrison:x');
  });

  tearDown(() => tearDownFakeChatList(client));

  Future<PressingFinger> pump(WidgetTester tester) async {
    await setUpFirmPress(tester);
    await pumpFakeChatList(tester, client);
    return PressingFinger(
      tester,
      tester.getCenter(find.text('Harrison Young')),
    );
  }

  Finder row() => find.descendant(
    of: find.byType(ChatListItem, skipOffstage: false).first,
    matching: find.byType(FirmPressCircle, skipOffstage: false),
    skipOffstage: false,
  );

  double progress(WidgetTester tester) =>
      tester.state<FirmPressCircleState>(row()).progress;

  /// Holds [curve], then waits until [closedAt] (the peek still closed)
  /// and [openAt] (open).
  Future<void> expectOpens(
    WidgetTester tester,
    PressingFinger finger,
    List<(int, int)> curve, {
    required int closedAt,
    required int openAt,
  }) async {
    await finger.play(curve);
    await finger.waitUntil(closedAt);
    expect(card, findsNothing, reason: 'closed at $closedAt ms');
    await finger.waitUntil(openAt);
    // Not settled: that would run the clock on past [openAt].
    expect(card, findsOneWidget, reason: 'open at $openAt ms');
    await tester.pumpAndSettle();
    expect(find.byType(SelectedChatMark), findsNothing);
    await finger.lift();
    await finishFakeChatList(tester, client);
  }

  testWidgets('held at 218 from 250 ms, it opens 450 ms later', (tester) async {
    final finger = await pump(tester);
    await expectOpens(
      tester,
      finger,
      [(0, 60), (150, 165), (250, 218)],
      closedAt: 690,
      openAt: 710,
    );
  });

  testWidgets('the measured firm press, armed at 150 ms, opens at about '
      '792 ms', (tester) async {
    final finger = await pump(tester);
    // Up to 600 ms: it opens before the curve's sample at 800.
    await expectOpens(
      tester,
      finger,
      firmCurve.sublist(0, 5),
      closedAt: 785,
      openAt: 800,
    );
  });

  testWidgets('held at 200, it opens at about 985 ms', (tester) async {
    final finger = await pump(tester);
    await expectOpens(
      tester,
      finger,
      [(0, 60), (150, 165), (300, 200)],
      closedAt: 975,
      openAt: 995,
    );
  });

  testWidgets('held just over the arming level, it opens no sooner than '
      '1.3 s', (tester) async {
    final finger = await pump(tester);
    // 171 from 150 ms: 1.22 s from arming.
    await expectOpens(
      tester,
      finger,
      [(0, 60), (150, 171)],
      closedAt: 1360,
      openAt: 1375,
    );
  });

  testWidgets('169 does not arm: a long press at 500 ms, and no peek', (
    tester,
  ) async {
    final finger = await pump(tester);
    await finger.play([(0, 60), (150, 165), (300, 167), (400, 169)]);
    expect(progress(tester), lessThan(0.2));
    await finger.waitUntil(499);
    expect(find.byType(SelectedChatMark), findsNothing);
    await finger.waitUntil(500);
    expect(find.byType(SelectedChatMark), findsOneWidget);
    await finger.play([(600, 200), (800, 218)]);
    await finger.waitUntil(2500);
    expect(card, findsNothing);
    await finger.lift();
    await finishFakeChatList(tester, client);
  });

  testWidgets('170 arms', (tester) async {
    final finger = await pump(tester);
    await finger.play([(0, 60), (150, 165), (300, 170)]);
    await finger.waitUntil(500);
    // The long press waits for the press, which opens about 1.23 s after
    // arming.
    expect(find.byType(SelectedChatMark), findsNothing);
    await finger.waitUntil(1600);
    await tester.pumpAndSettle();
    expect(card, findsOneWidget);
    await finger.lift();
    await finishFakeChatList(tester, client);
  });

  testWidgets('eased below 160 it shrinks, and pressed again it grows on '
      'from there', (tester) async {
    final finger = await pump(tester);
    await finger.play([(0, 60), (150, 170), (300, 210)]);
    await finger.waitUntil(500);
    final before = progress(tester);
    await finger.press(500, 150);
    await finger.waitUntil(540);
    final eased = progress(tester);
    expect(eased, lessThan(before));
    expect(eased, greaterThan(0));
    // Still held back: the long press has not taken the touch.
    expect(find.byType(SelectedChatMark), findsNothing);
    await finger.press(560, 210);
    await finger.waitUntil(600);
    expect(progress(tester), greaterThan(eased));
    await finger.waitUntil(1100);
    await tester.pumpAndSettle();
    expect(card, findsOneWidget);
    expect(find.byType(SelectedChatMark), findsNothing);
    await finger.lift();
    await finishFakeChatList(tester, client);
  });

  testWidgets('eased off for good, the long press takes the touch once the '
      'progress has drained', (tester) async {
    final finger = await pump(tester);
    // Armed at 150; at 600 the progress is about 0.51, which drains in
    // about 154 ms.
    await finger.play(easedCurve);
    await finger.waitUntil(745);
    expect(find.byType(SelectedChatMark), findsNothing);
    await finger.waitUntil(760);
    expect(find.byType(SelectedChatMark), findsOneWidget);
    await finger.waitUntil(2000);
    expect(card, findsNothing);
    await finger.lift();
    await finishFakeChatList(tester, client);
  });

  testWidgets('the circle follows the progress: faster when harder', (
    tester,
  ) async {
    final finger = await pump(tester);
    await finger.play([(0, 60), (150, 170), (300, 190)]);
    final armed = progress(tester);
    await finger.waitUntil(400);
    final slow = progress(tester) - armed;
    await finger.press(400, 218);
    await finger.waitUntil(500);
    final fast = progress(tester) - armed - slow;
    // 100 ms at 190 against 100 ms at 218: 0.45 s to open against 0.86 s.
    expect(fast, greaterThan(slow * 1.7));
    await finger.lift();
    await finishFakeChatList(tester, client);
  });
}
