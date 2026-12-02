// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

// ignore_for_file: depend_on_referenced_packages

import 'dart:ui' show GestureSettings;

import 'package:fluffychat/config/setting_keys.dart';
import 'package:fluffychat/pages/chat_list/chat_list_item.dart';
import 'package:fluffychat/pages/chat_list/chat_list_selection.dart';
import 'package:fluffychat/pages/chat_list/chat_list_swipe.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import 'chat_list_fakes.dart';

/// A firm press whose finger drifts, as a thumb pressed in firmly does, on
/// a phone whose touch slop is a Pixel's 8 dp. Past the slop the list takes
/// the touch to scroll, but the press goes on until the finger has moved 36
/// from where it went down or has left its row; once the press is armed,
/// the list, the row's swipe and a pin's drag stay where they are under the
/// finger. The figures are spelled out here rather than read from the code
/// under test: a touch arms at 170 of 255 within 400 ms.
void main() {
  late FakeChatListClient client;
  late Map<String, FakeChatListRoom> rooms;
  late GoRouter router;

  final card = find.byKey(const ValueKey('chat-peek-card'));

  setUp(() async {
    client = await setUpFakeChatList('firm press drift test');
    // The settings store outlives each test, so start from the defaults:
    // a swipe right marks a chat unread.
    for (final setting in [
      AppSettings.chatListSwipe,
      AppSettings.chatListSwipeRight,
      AppSettings.chatListSwipeLeft,
    ]) {
      await AppSettings.store.remove(setting.key);
    }
    // More rows than the window holds, so the list can scroll.
    rooms = {
      for (var i = 0; i < 20; i++)
        'Chat $i': addFakeChat(
          client,
          '!c$i:x',
          'Chat $i',
          partner: '@p$i:x',
          lastMessageTime: DateTime(2026, 1, 28 - i),
        )..setMessages(['Hello from $i'], partner: '@p$i:x'),
    };
  });

  tearDown(() {
    swipeActionsChanged.value++;
    tearDownFakeChatList(client);
  });

  Finder row(String name) => find
      .ancestor(of: find.text(name), matching: find.byType(ChatListItem))
      .first;

  /// Shows the list with a Pixel's touch slop, and a finger over the middle
  /// of [target] (Chat 3's row), or at [at] in it.
  Future<PressingFinger> pump(
    WidgetTester tester, {
    Finder? target,
    Offset Function(Rect target)? at,
  }) async {
    tester.view.gestureSettings = GestureSettings(
      physicalTouchSlop: 8 * tester.view.devicePixelRatio,
    );
    addTearDown(tester.view.resetGestureSettings);
    await setUpFirmPress(tester);
    router = await pumpFakeChatList(tester, client);
    final rect = tester.getRect(target ?? row('Chat 3'));
    return PressingFinger(tester, at?.call(rect) ?? rect.center);
  }

  /// The chat list's own scroll position.
  ScrollPosition list(WidgetTester tester) => tester
      .state<ScrollableState>(
        find
            .byWidgetPredicate(
              (widget) =>
                  widget is Scrollable &&
                  widget.axisDirection == AxisDirection.down,
            )
            .first,
      )
      .position;

  Future<void> finish(WidgetTester tester) =>
      finishFakeChatList(tester, client);

  testWidgets('a drift before the press is armed scrolls the list a little, '
      'and once armed the list holds still and the press peeks', (
    tester,
  ) async {
    final finger = await pump(tester);
    final position = list(tester);
    final from = finger.position;
    await finger.trace(from, [
      (0, Offset.zero, 60),
      (60, const Offset(0, -4), 100),
      // Past the 8 dp slop: the list takes the touch and scrolls with it.
      (110, const Offset(0, -12), 140),
      (140, const Offset(0, -18), 160),
    ]);
    expect(position.pixels, greaterThan(0));
    // 175 arms it.
    await finger.trace(from, [(170, const Offset(0, -22), 175)]);
    final held = position.pixels;
    await finger.trace(from, [
      (250, const Offset(0, -28), 195),
      (350, const Offset(0, -32), 210),
      (450, const Offset(0, -34), 218),
    ]);
    expect(position.pixels, held);
    await finger.waitUntil(1500);
    await tester.pumpAndSettle();
    expect(card, findsOneWidget);
    expect(find.byType(SelectedChatMark), findsNothing);
    // The finger slides on over the peek; the list behind stays put.
    await finger.drag(const Offset(0, 120), pressure: 210);
    expect(position.pixels, held);
    await finger.lift();
    expect(position.pixels, held);
    await finish(tester);
  });

  testWidgets('an armed press that drifts past the slop keeps the list still '
      'and peeks', (tester) async {
    final finger = await pump(tester);
    final position = list(tester);
    final from = finger.position;
    await finger.trace(from, [
      (0, Offset.zero, 60),
      (150, Offset.zero, 180),
      (200, const Offset(0, -6), 190),
      (250, const Offset(0, -14), 200),
      (300, const Offset(0, -22), 205),
      (400, const Offset(0, -30), 210),
    ]);
    expect(position.pixels, 0);
    await finger.waitUntil(1500);
    await tester.pumpAndSettle();
    expect(card, findsOneWidget);
    expect(find.byType(SelectedChatMark), findsNothing);
    expect(position.pixels, 0);
    await finger.lift();
    await finish(tester);
  });

  testWidgets('a peek that opens before the long press falls due keeps the '
      'list still as the finger slides on over it', (tester) async {
    final finger = await pump(tester);
    final position = list(tester);
    // 218 from 30 ms opens at 480 ms, while the list may still take the
    // touch to scroll.
    await finger.play([(0, 60), (30, 218)]);
    await finger.waitUntil(490);
    expect(card, findsOneWidget);
    await finger.drag(const Offset(0, -120), pressure: 218);
    expect(position.pixels, 0);
    await finger.lift();
    expect(position.pixels, 0);
    await finish(tester);
  });

  testWidgets('a slow scroll whose pressure stays under 170 scrolls and '
      'opens nothing', (tester) async {
    final finger = await pump(tester);
    final position = list(tester);
    await finger.trace(finger.position, [
      (0, Offset.zero, 60),
      (100, const Offset(0, -6), 120),
      (200, const Offset(0, -14), 150),
      (300, const Offset(0, -22), 165),
      (390, const Offset(0, -30), 169),
    ]);
    // The 30 the finger moved, less the 14 at which the list took the touch.
    expect(position.pixels, closeTo(16, 0.5));
    await finger.waitUntil(1500);
    expect(card, findsNothing);
    expect(find.byType(SelectedChatMark), findsNothing);
    await finger.lift();
    // Nor is it a tap.
    expect(router.state.uri.path, '/rooms');
    await finish(tester);
  });

  testWidgets('a scroll pressed hard, but 36 away before its pressure '
      'arrives, scrolls on and opens nothing', (tester) async {
    final finger = await pump(tester);
    final position = list(tester);
    await finger.trace(finger.position, [
      (0, Offset.zero, 60),
      (16, const Offset(0, -12), 110),
      (32, const Offset(0, -28), 150),
      (48, const Offset(0, -44), 180),
      (64, const Offset(0, -60), 200),
      (80, const Offset(0, -80), 210),
    ]);
    // The 80 the finger moved, less the 12 at which the list took the touch.
    expect(position.pixels, closeTo(68, 0.5));
    await finger.waitUntil(1500);
    expect(card, findsNothing);
    expect(find.byType(SelectedChatMark), findsNothing);
    await finger.lift();
    await finish(tester);
  });

  testWidgets('a finger that slides off its row lets the press go', (
    tester,
  ) async {
    // Just under the top of the row.
    final finger = await pump(
      tester,
      at: (rect) => Offset(rect.center.dx, rect.top + 3),
    );
    await finger.trace(finger.position, [
      (0, Offset.zero, 60),
      (150, Offset.zero, 180),
      (200, const Offset(0, -6), 190),
      (250, const Offset(0, -12), 200),
    ]);
    await finger.waitUntil(1500);
    expect(card, findsNothing);
    expect(find.byType(SelectedChatMark), findsNothing);
    await finger.lift();
    await finish(tester);
  });

  testWidgets('a sideways drift swipes the row a little, and once armed the '
      'swipe stops: the peek opens and no swipe action follows', (
    tester,
  ) async {
    final finger = await pump(tester);
    double swipe() => tester
        .widget<SwipeRowFrame>(
          find
              .ancestor(
                of: find.text('Chat 3'),
                matching: find.byType(SwipeRowFrame),
              )
              .first,
        )
        .offset;
    await finger.trace(finger.position, [
      (0, Offset.zero, 60),
      (60, const Offset(6, 0), 120),
      // Past the slop: the swipe takes the touch.
      (110, const Offset(14, 0), 150),
      (170, const Offset(20, 0), 175),
      (300, const Offset(24, 0), 200),
    ]);
    expect(swipe(), inInclusiveRange(1, 24));
    final held = swipe();
    await finger.waitUntil(1500);
    await tester.pumpAndSettle();
    expect(card, findsOneWidget);
    // Far enough to mark the chat unread, were the row still swiping.
    await finger.drag(const Offset(300, 0), pressure: 210);
    expect(swipe(), held);
    await finger.cancel();
    expect(rooms['Chat 3']!.calls, isNot(contains('unread:true')));
    await finish(tester);
  });

  testWidgets('an armed pin that drifts after its hold time is not lifted, '
      'and peeks', (tester) async {
    rooms['Chat 0']!.pin(0.25);
    final bea = rooms['Chat 1']!..pin(0.5);
    final finger = await pump(tester, target: find.text('Chat 1'));
    final from = finger.position;
    await finger.trace(from, [
      (0, Offset.zero, 60),
      (150, Offset.zero, 180),
      (300, Offset.zero, 200),
      (450, Offset.zero, 210),
      // The hold falls due at 500 ms and waits for the press.
      (520, Offset.zero, 212),
      (540, const Offset(-6, 0), 214),
      (560, const Offset(-14, 0), 216),
      (580, const Offset(-20, 0), 218),
    ]);
    await finger.waitUntil(1500);
    await tester.pumpAndSettle();
    expect(card, findsOneWidget);
    expect(find.byType(SelectedChatMark), findsNothing);
    expect(bea.calls, isNot(contains(startsWith('tag:'))));
    await finger.lift();
    await finish(tester);
  });
}
