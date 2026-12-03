// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

// ignore_for_file: depend_on_referenced_packages

import 'dart:ui' show GestureSettings;

import 'package:fluffychat/config/themes.dart';
import 'package:fluffychat/pages/chat_list/chat_list_selection.dart';
import 'package:fluffychat/pages/chat_list/chat_list_swipe.dart';
import 'package:fluffychat/utils/merged_contacts/network_colors.dart';
import 'package:fluffychat/utils/platform_infos.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../widgets/render_pixels.dart';
import 'chat_list_fakes.dart';

/// The gesture map of a chat list row outside selection mode: a firm press
/// (Android's deep press, mocked here over its channel) peeks at the chat, a
/// long press selects it, and a tap opens it. Where there is no deep press,
/// a long press held on for another 600 ms peeks instead.
///
/// A firm press peeks once its progress, which rises faster the harder it is
/// pressed, reaches the top; where the screen reports no usable pressure,
/// 900 ms after touch-down. The times are worked out from the pressures and
/// spelled out here rather than read from the code under test (see
/// peek_pressure_speed_test.dart for the curve).
void main() {
  late FakeChatListClient client;
  late FakeChatListRoom harrison;
  late FakeChatListRoom squad;
  late GoRouter router;
  late List<MethodCall> platformCalls;

  final card = find.byKey(const ValueKey('chat-peek-card'));
  final menu = find.byKey(const ValueKey('chat-peek-menu'));

  setUp(() async {
    client = await setUpFakeChatList('chat peek test');
    harrison = addFakeChat(
      client,
      '!imsg:x',
      'Harrison Young',
      partner: '@imessage_harrison:x',
      notificationCount: 1,
      lastMessageTime: DateTime(2026, 1, 5),
    );
    squad = addFakeChat(
      client,
      '!grp:x',
      'Squad Goals',
      lastMessageTime: DateTime(2026, 1, 2),
    );
    harrison.setMessages(
      ['Are we still on for Friday?', 'Yes! 7 at the usual place', 'Perfect'],
      partner: '@imessage_harrison:x',
      end: DateTime(2026, 1, 5, 18),
    );
    squad.setMessages(['Who is in for Saturday?', 'Me!']);
  });

  tearDown(() => tearDownFakeChatList(client));

  Future<void> pump(WidgetTester tester, {bool deepPress = true}) async {
    await setUpFirmPress(tester, supported: deepPress);
    platformCalls = [];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        platformCalls.add(call);
        return null;
      },
    );
    router = await pumpFakeChatList(tester, client);
  }

  Future<void> finish(WidgetTester tester) =>
      finishFakeChatList(tester, client);

  List<String> haptics() => [
    for (final call in platformCalls)
      if (call.method.startsWith('HapticFeedback.'))
        '${call.method}:${call.arguments}',
  ];

  /// Puts a finger on [target], sends the deep press it turns into and holds
  /// it until the peek opens, leaving the finger down.
  Future<TestGesture> pressFirmly(WidgetTester tester, Finder target) async {
    final at = tester.getCenter(target);
    final gesture = await tester.startGesture(at);
    await tester.pump(const Duration(milliseconds: 150));
    await sendFirmPress(tester, at);
    await tester.pump(const Duration(milliseconds: 760));
    await tester.pumpAndSettle();
    return gesture;
  }

  /// Presses the row of [name] firmly and lets go. The finger is held down
  /// for a moment first, as a deep press takes a moment to be recognised.
  Future<void> peek(WidgetTester tester, String name) async {
    final gesture = await pressFirmly(tester, find.text(name));
    await gesture.up();
    await tester.pumpAndSettle();
  }

  testWidgets('a firm press on the row peeks, with a heavy haptic', (
    tester,
  ) async {
    await pump(tester);
    await peek(tester, 'Harrison Young');
    expect(card, findsOneWidget);
    expect(menu, findsOneWidget);
    expect(find.byType(ChatListSelectionBar), findsNothing);
    expect(find.byType(SelectedChatMark), findsNothing);
    expect(router.state.uri.path, '/rooms');
    // The firm tap iMessage gives as its menu opens.
    expect(haptics(), [
      'HapticFeedback.vibrate:HapticFeedbackType.heavyImpact',
    ]);
    await finish(tester);
  });

  group('pressure', () {
    final row = find.text('Harrison Young');
    const heavy = 'HapticFeedback.vibrate:HapticFeedbackType.heavyImpact';
    const longPress = 'HapticFeedback.vibrate:null';

    /// Exactly the peek, or exactly the long press's selection, has happened
    /// (or neither), each with its own haptic and no other.
    void expectOnly(
      WidgetTester tester, {
      bool peek = false,
      bool select = false,
    }) {
      expect(card, peek ? findsOneWidget : findsNothing);
      expect(
        find.byType(SelectedChatMark),
        select ? findsOneWidget : findsNothing,
      );
      expect(haptics(), [if (peek) heavy, if (select) longPress]);
      expect(router.state.uri.path, '/rooms');
    }

    /// A finger on each target a row has: its text and its avatar.
    final targets = {
      'the row': () => row,
      'the avatar': () => chatRowAvatar('Harrison Young'),
    };

    for (final MapEntry(key: name, value: target) in targets.entries) {
      PressingFinger fingerOn(WidgetTester tester) =>
          PressingFinger(tester, tester.getCenter(target()));

      group('on $name', () {
        testWidgets('the measured firm press opens at about 792 ms, and not '
            'before', (tester) async {
          await pump(tester);
          final finger = fingerOn(tester);
          await finger.play(firmCurve.sublist(0, 5));
          await finger.waitUntil(788);
          expectOnly(tester);
          await finger.waitUntil(796);
          expectOnly(tester, peek: true);
          await tester.pumpAndSettle();
          expectOnly(tester, peek: true);
          await finger.lift();
          expectOnly(tester, peek: true);
          await finish(tester);
        });

        testWidgets('one that jitters between the two levels still opens', (
          tester,
        ) async {
          await pump(tester);
          final finger = fingerOn(tester);
          // Armed at 190, then never under 160: slow, but it opens, at
          // about 1347 ms.
          await finger.play([
            (0, 60),
            (150, 190),
            (250, 168),
            (400, 161),
            (600, 178),
            (850, 162),
          ]);
          await finger.waitUntil(1340);
          expectOnly(tester);
          await finger.waitUntil(1355);
          expectOnly(tester, peek: true);
          await tester.pumpAndSettle();
          await finger.lift();
          await finish(tester);
        });

        testWidgets('one eased off at 600 ms becomes a long press once its '
            'progress has drained', (tester) async {
          await pump(tester);
          final finger = fingerOn(tester);
          await finger.play(easedCurve.sublist(0, 4));
          await finger.waitUntil(599);
          expectOnly(tester);
          // 0.51 of the progress drains in about 154 ms.
          await finger.press(600, 120);
          await finger.waitUntil(745);
          expectOnly(tester);
          await finger.waitUntil(760);
          expectOnly(tester, select: true);
          // Too late to press on: the long press has the touch.
          await finger.press(800, 230);
          await finger.waitUntil(2000);
          expectOnly(tester, select: true);
          await finger.lift();
          expectOnly(tester, select: true);
          await finish(tester);
        });

        testWidgets('one eased off at 400 ms is a long press at the usual '
            'time', (tester) async {
          await pump(tester);
          final finger = fingerOn(tester);
          await finger.play([(0, 60), (150, 180), (400, 120)]);
          await finger.waitUntil(499);
          expectOnly(tester);
          await finger.waitUntil(500);
          expectOnly(tester, select: true);
          await finger.lift();
          expectOnly(tester, select: true);
          await finish(tester);
        });

        testWidgets('one lifted at 700 ms is a long press, not a tap', (
          tester,
        ) async {
          await pump(tester);
          final finger = fingerOn(tester);
          await finger.play(firmCurve.sublist(0, 5));
          await finger.waitUntil(700);
          expectOnly(tester);
          await finger.lift();
          expectOnly(tester, select: true);
          await finish(tester);
        });

        testWidgets('a brief hard tap is a tap', (tester) async {
          await pump(tester);
          final finger = fingerOn(tester);
          await finger.play([(0, 60), (100, 190), (200, 210)]);
          await finger.lift();
          expect(card, findsNothing);
          expect(find.byType(SelectedChatMark), findsNothing);
          expect(router.state.uri.path, '/rooms/!imsg:x');
          expect(haptics(), isEmpty);
          await finish(tester);
        });

        testWidgets('a normal long press fires at 500 ms and never opens', (
          tester,
        ) async {
          await pump(tester);
          final finger = fingerOn(tester);
          await finger.play(normalCurve.sublist(0, 3));
          await finger.waitUntil(499);
          expectOnly(tester);
          await finger.waitUntil(500);
          expectOnly(tester, select: true);
          await finger.play(normalCurve.sublist(3));
          await finger.waitUntil(2500);
          expectOnly(tester, select: true);
          await finger.lift();
          expectOnly(tester, select: true);
          await finish(tester);
        });

        testWidgets('a finger that moves 36 away after arming, before the '
            'long press, does neither', (tester) async {
          await pump(tester);
          final finger = fingerOn(tester);
          await finger.play([(0, 60), (150, 180)]);
          await finger.drag(const Offset(0, -60), pressure: 200);
          await finger.waitUntil(2000);
          expectOnly(tester);
          await finger.lift();
          expectOnly(tester);
          await finish(tester);
        });

        testWidgets('one that drifts after the long press time, but not 36 '
            'away, still opens', (tester) async {
          await pump(tester);
          final finger = fingerOn(tester);
          await finger.play(firmCurve.sublist(0, 5));
          await finger.drag(const Offset(0, 20), pressure: 218);
          expectOnly(tester);
          await finger.waitUntil(1000);
          await tester.pumpAndSettle();
          expectOnly(tester, peek: true);
          await finger.lift();
          await finish(tester);
        });

        testWidgets('one that moves 36 away after the long press time is a '
            'long press', (tester) async {
          await pump(tester);
          final finger = fingerOn(tester);
          await finger.play(firmCurve.sublist(0, 5));
          expectOnly(tester);
          await finger.drag(const Offset(0, 60), pressure: 210);
          expectOnly(tester, select: true);
          await finger.waitUntil(2000);
          await finger.lift();
          expectOnly(tester, select: true);
          await finish(tester);
        });

        testWidgets('a second finger elsewhere turns it into a long press', (
          tester,
        ) async {
          await pump(tester);
          final finger = fingerOn(tester);
          await finger.play(firmCurve.sublist(0, 5));
          final other = await tester.startGesture(const Offset(400, 550));
          await tester.pump();
          expectOnly(tester, select: true);
          await finger.waitUntil(2000);
          expectOnly(tester, select: true);
          await other.up();
          await finger.lift();
          expectOnly(tester, select: true);
          await finish(tester);
        });

        testWidgets('a second finger before the long press leaves the first '
            'an ordinary hold', (tester) async {
          await pump(tester);
          final finger = fingerOn(tester);
          await finger.play([(0, 60), (150, 180)]);
          final other = await tester.startGesture(const Offset(400, 550));
          await finger.press(300, 200);
          await finger.waitUntil(499);
          expectOnly(tester);
          await finger.waitUntil(500);
          expectOnly(tester, select: true);
          await finger.waitUntil(1500);
          expectOnly(tester, select: true);
          await other.up();
          await finger.lift();
          await finish(tester);
        });

        testWidgets('a cancelled touch does nothing', (tester) async {
          await pump(tester);
          final finger = fingerOn(tester);
          await finger.play(firmCurve.sublist(0, 5));
          await finger.cancel();
          await tester.pump(const Duration(seconds: 2));
          expectOnly(tester);
          await finish(tester);
        });

        testWidgets('a row that goes away drops it', (tester) async {
          await pump(tester);
          final finger = fingerOn(tester);
          await finger.play(firmCurve.sublist(0, 5));
          await tester.pumpWidget(const SizedBox());
          await tester.pump(const Duration(seconds: 2));
          expect(haptics(), isEmpty);
          await finger.lift();
          await finish(tester);
        });

        testWidgets('a deep press only arms, and needs the pressure held '
            'where it is known', (tester) async {
          await pump(tester);
          // Too light for the threshold, so only the deep press arms it.
          final finger = fingerOn(tester);
          // At 165 it opens slowly, about 1432 ms after touch-down.
          await finger.play([(0, 60), (150, 165)]);
          await sendFirmPress(tester, finger.position);
          await finger.waitUntil(1425);
          expectOnly(tester);
          await finger.waitUntil(1440);
          expectOnly(tester, peek: true);
          await tester.pumpAndSettle();
          await finger.lift();
          await finish(tester);
        });

        testWidgets('a deep press that is eased off becomes a long press', (
          tester,
        ) async {
          await pump(tester);
          final finger = fingerOn(tester);
          await finger.play([(0, 60), (150, 165)]);
          await sendFirmPress(tester, finger.position);
          await finger.waitUntil(600);
          expectOnly(tester);
          // 0.43 of the progress drains in about 129 ms.
          await finger.press(700, 150);
          await finger.waitUntil(820);
          expectOnly(tester);
          await finger.waitUntil(835);
          expectOnly(tester, select: true);
          await finger.waitUntil(1500);
          expectOnly(tester, select: true);
          await finger.lift();
          await finish(tester);
        });

        testWidgets('a deep press below the release level does not arm', (
          tester,
        ) async {
          await pump(tester);
          final finger = fingerOn(tester);
          await finger.play([(0, 60), (150, 150)]);
          await sendFirmPress(tester, finger.position);
          await finger.waitUntil(500);
          expectOnly(tester, select: true);
          await finger.lift();
          await finish(tester);
        });

        testWidgets('a deep press without usable pressure is held for 900 '
            'ms', (tester) async {
          await pump(tester);
          final at = tester.getCenter(target());
          final gesture = await tester.startGesture(at);
          await tester.pump(const Duration(milliseconds: 150));
          await sendFirmPress(tester, at);
          await tester.pump(const Duration(milliseconds: 749));
          expectOnly(tester);
          await tester.pump(const Duration(milliseconds: 1));
          await tester.pumpAndSettle();
          expectOnly(tester, peek: true);
          await gesture.up();
          await finish(tester);
        });
      });
    }

    testWidgets('a drift past the device\'s own touch slop, where the list '
        'takes the touch to scroll, does not end it', (tester) async {
      tester.view.gestureSettings = GestureSettings(
        physicalTouchSlop: 8 * tester.view.devicePixelRatio,
      );
      addTearDown(tester.view.resetGestureSettings);
      await pump(tester);
      final finger = PressingFinger(tester, tester.getCenter(row));
      await finger.play([(0, 60), (150, 180)]);
      await finger.drag(const Offset(0, -12), pressure: 200);
      await finger.waitUntil(2000);
      await tester.pumpAndSettle();
      expectOnly(tester, peek: true);
      await finger.lift();
      await finish(tester);
    });

    testWidgets('a swipe 36 away after arming lets the press go, and does '
        'not swipe the row', (tester) async {
      await pump(tester);
      final finger = PressingFinger(tester, tester.getCenter(row));
      await finger.play([(0, 60), (150, 180)]);
      await finger.drag(const Offset(60, 0), pressure: 200);
      await finger.waitUntil(2000);
      expect(card, findsNothing);
      expect(find.byType(SelectedChatMark), findsNothing);
      expect(
        tester
            .widget<SwipeRowFrame>(
              find.ancestor(of: row, matching: find.byType(SwipeRowFrame)),
            )
            .offset,
        0,
      );
      await finger.lift();
      await finish(tester);
    });

    testWidgets('a tap keeps its sound', (tester) async {
      await pump(tester);
      await tester.tap(row);
      await tester.pumpAndSettle();
      expect(
        platformCalls.where((c) => c.method == 'SystemSound.play'),
        hasLength(1),
      );
      await finish(tester);
    });
  });

  testWidgets('a long press on the row selects it, and peeks at nothing', (
    tester,
  ) async {
    await pump(tester);
    await tester.longPress(find.text('Harrison Young'));
    await tester.pumpAndSettle();
    expect(card, findsNothing);
    expect(find.byType(ChatListSelectionBar), findsOneWidget);
    expect(find.byType(SelectedChatMark), findsOneWidget);
    expect(router.state.uri.path, '/rooms');
    // Android's own long press effect.
    expect(haptics(), ['HapticFeedback.vibrate:null']);
    await finish(tester);
  });

  testWidgets('holding on after a firm press selects and opens nothing', (
    tester,
  ) async {
    await pump(tester);
    final gesture = await pressFirmly(tester, find.text('Harrison Young'));
    expect(card, findsOneWidget);
    // Past the point where a long press would have fired.
    await tester.pump(const Duration(seconds: 2));
    await gesture.up();
    await tester.pumpAndSettle();
    expect(card, findsOneWidget);
    expect(find.byType(ChatListSelectionBar), findsNothing);
    expect(find.byType(SelectedChatMark), findsNothing);
    expect(router.state.uri.path, '/rooms');
    expect(haptics(), [
      'HapticFeedback.vibrate:HapticFeedbackType.heavyImpact',
    ]);
    await finish(tester);
  });

  testWidgets('a firm press that comes after a long press does nothing', (
    tester,
  ) async {
    await pump(tester);
    final at = tester.getCenter(find.text('Harrison Young'));
    final gesture = await tester.startGesture(at);
    await tester.pump(kLongPressTimeout + const Duration(milliseconds: 50));
    expect(find.byType(SelectedChatMark), findsOneWidget);
    await sendFirmPress(tester, at);
    await gesture.up();
    await tester.pumpAndSettle();
    expect(card, findsNothing);
    expect(find.byType(SelectedChatMark), findsOneWidget);
    await finish(tester);
  });

  testWidgets('a firm press on the avatar peeks too', (tester) async {
    await pump(tester);
    final gesture = await pressFirmly(tester, chatRowAvatar('Squad Goals'));
    await gesture.up();
    await tester.pumpAndSettle();
    expect(card, findsOneWidget);
    expect(find.byType(SelectedChatMark), findsNothing);
    expect(router.state.uri.path, '/rooms');
    await finish(tester);
  });

  testWidgets('while selecting a firm press does not peek, and a long press '
      'picks the row', (tester) async {
    await pump(tester);
    await tester.longPress(chatRowAvatar('Squad Goals'));
    await tester.pumpAndSettle();
    final at = tester.getCenter(find.text('Harrison Young'));
    final gesture = await tester.startGesture(at);
    await tester.pump(const Duration(milliseconds: 150));
    await sendFirmPress(tester, at);
    await tester.pump(kLongPressTimeout);
    await gesture.up();
    await tester.pumpAndSettle();
    expect(card, findsNothing);
    expect(find.byType(SelectedChatMark), findsNWidgets(2));
    await finish(tester);
  });

  group('without deep press', () {
    testWidgets('a long press selects', (tester) async {
      await pump(tester, deepPress: false);
      await tester.longPress(find.text('Harrison Young'));
      await tester.pumpAndSettle();
      expect(card, findsNothing);
      expect(find.byType(SelectedChatMark), findsOneWidget);
      await finish(tester);
    });

    testWidgets('holding the long press on for 600 ms more peeks and puts '
        'the selection back', (tester) async {
      await pump(tester, deepPress: false);
      final gesture = await tester.startGesture(
        tester.getCenter(find.text('Harrison Young')),
      );
      await tester.pump(kLongPressTimeout + const Duration(milliseconds: 50));
      expect(find.byType(SelectedChatMark), findsOneWidget);
      await tester.pump(const Duration(milliseconds: 650));
      await tester.pumpAndSettle();
      expect(card, findsOneWidget);
      expect(find.byType(ChatListSelectionBar), findsNothing);
      await gesture.up();
      await tester.pumpAndSettle();
      expect(card, findsOneWidget);
      expect(router.state.uri.path, '/rooms');
      await finish(tester);
    });
  });

  testWidgets('the card shows the recent messages and the chat', (
    tester,
  ) async {
    await pump(tester);
    await peek(tester, 'Harrison Young');
    for (final body in [
      'Are we still on for Friday?',
      'Yes! 7 at the usual place',
      'Perfect',
    ]) {
      expect(
        find.descendant(of: card, matching: find.text(body)),
        findsOneWidget,
      );
    }
    expect(
      find.descendant(of: card, matching: find.text('Harrison Young')),
      findsOneWidget,
    );
    // The newest message is at the bottom.
    expect(
      tester.getTopLeft(find.text('Perfect').last).dy,
      greaterThan(
        tester.getTopLeft(find.text('Are we still on for Friday?')).dy,
      ),
    );
    await finish(tester);
  });

  group('bubble colours', () {
    /// An iMessage blue picked on the phone, as in the report.
    const picked = Color(0xFF2196F3);

    setUp(() => NetworkColors.pick('imessage', picked));
    tearDown(() => NetworkColors.pick('imessage', null));

    Finder inCard(String text) => find.descendant(
      of: card,
      matching: find.text(text, findRichText: true),
    );

    testWidgets('the user\'s bubbles take the network colour, as in the '
        'chat', (tester) async {
      await pump(tester);
      await peek(tester, 'Harrison Young');
      final theme = Theme.of(tester.element(card));
      final own = await bubbleEdgeColors(
        tester,
        inCard('Yes! 7 at the usual place'),
      );
      expect(own, isNotEmpty);
      expect(own.toSet(), {picked});
      // The other side keeps its own colour.
      final other = await bubbleEdgeColors(
        tester,
        inCard('Are we still on for Friday?'),
      );
      expect(other.toSet(), {theme.colorScheme.surfaceContainerHigh});
      await finish(tester);
    });

    testWidgets('a plain Matrix chat\'s bubbles are the theme\'s one flat '
        'colour', (tester) async {
      squad.setMessages(['Who is in for Saturday?', 'Count me in for that']);
      await pump(tester);
      await peek(tester, 'Squad Goals');
      final theme = Theme.of(tester.element(card));
      final own = await bubbleEdgeColors(
        tester,
        inCard('Count me in for that'),
      );
      expect(own, isNotEmpty);
      expect(own.toSet(), {theme.bubbleColor});
      await finish(tester);
    });
  });

  testWidgets('peeking marks nothing read and a tap beside it closes it', (
    tester,
  ) async {
    await pump(tester);
    await peek(tester, 'Harrison Young');
    await tester.tapAt(const Offset(4, 4));
    await tester.pumpAndSettle();
    expect(card, findsNothing);
    expect(router.state.uri.path, '/rooms');
    // The timeline was read, and no read marker or unread mark moved.
    expect(harrison.calls, ['timeline']);
    await finish(tester);
  });

  testWidgets('back closes the peek', (tester) async {
    await pump(tester);
    await peek(tester, 'Harrison Young');
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(card, findsNothing);
    expect(router.state.uri.path, '/rooms');
    await finish(tester);
  });

  group('Escape closes the peek', () {
    tearDown(() => PlatformInfos.debugOperatingSystem = null);

    // Where a peek can open with a keyboard at hand: a held click on macOS,
    // a touchscreen on Windows, an iPad with a keyboard.
    for (final os in ['macos', 'windows', 'ios']) {
      testWidgets('on $os, with nothing else focused', (tester) async {
        PlatformInfos.debugOperatingSystem = os;
        await pump(tester);
        await peek(tester, 'Harrison Young');
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pumpAndSettle();
        expect(card, findsNothing);
        expect(router.state.uri.path, '/rooms');
        await finish(tester);
      });

      testWidgets('on $os, while a row of the list held the focus, which '
          'gets it back', (tester) async {
        PlatformInfos.debugOperatingSystem = os;
        await pump(tester);
        // As a click or Tab leaves it on another row of the list.
        final row = Focus.of(tester.element(find.text('Squad Goals')));
        row.requestFocus();
        await tester.pump();
        expect(row.hasPrimaryFocus, isTrue);
        await peek(tester, 'Harrison Young');
        expect(row.hasFocus, isFalse);
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pumpAndSettle();
        expect(card, findsNothing);
        expect(router.state.uri.path, '/rooms');
        expect(row.hasPrimaryFocus, isTrue);
        await finish(tester);
      });
    }
  });

  testWidgets('a tap on the card opens the chat', (tester) async {
    await pump(tester);
    await peek(tester, 'Harrison Young');
    await tester.tap(
      find.descendant(of: card, matching: find.text('Harrison Young')),
    );
    await tester.pumpAndSettle();
    expect(card, findsNothing);
    expect(router.state.uri.path, '/rooms/!imsg:x');
    await finish(tester);
  });

  testWidgets('the menu acts on the chat and closes the peek', (tester) async {
    await pump(tester);
    await peek(tester, 'Squad Goals');
    for (final label in [
      'Pin',
      'Hide alerts',
      'Mark as unread',
      'Leave conversation',
    ]) {
      expect(
        find.descendant(of: menu, matching: find.text(label)),
        findsOneWidget,
      );
    }
    await tester.tap(find.descendant(of: menu, matching: find.text('Pin')));
    await tester.pumpAndSettle();
    expect(card, findsNothing);
    expect(squad.calls, ['timeline', 'favourite:true']);

    // An unread chat offers to mark it read, which only the menu does.
    await peek(tester, 'Harrison Young');
    await tester.tap(
      find.descendant(of: menu, matching: find.text('Mark as read')),
    );
    await tester.pumpAndSettle();
    expect(harrison.calls, ['timeline', 'read']);
    await finish(tester);
  });

  testWidgets('sliding the finger onto an entry and lifting picks it', (
    tester,
  ) async {
    await pump(tester);
    final gesture = await pressFirmly(tester, find.text('Squad Goals'));
    expect(card, findsOneWidget);

    final mute = find.descendant(of: menu, matching: find.text('Hide alerts'));
    final pin = find.descendant(of: menu, matching: find.text('Pin'));
    await gesture.moveTo(tester.getCenter(pin));
    await tester.pump();
    await gesture.moveTo(tester.getCenter(mute));
    await tester.pump();
    // A tick for each entry reached.
    expect(haptics().where((h) => h.endsWith('selectionClick')).length, 2);
    await gesture.up();
    await tester.pumpAndSettle();
    expect(card, findsNothing);
    expect(squad.calls, ['timeline', 'push:mentionsOnly']);
    await finish(tester);
  });

  testWidgets('lifting the finger without sliding leaves the peek open', (
    tester,
  ) async {
    await pump(tester);
    final gesture = await pressFirmly(tester, find.text('Squad Goals'));
    await gesture.up();
    await tester.pumpAndSettle();
    expect(card, findsOneWidget);
    expect(squad.calls, ['timeline']);
    await finish(tester);
  });

  testWidgets('a long press on the avatar selects, and a tap opens', (
    tester,
  ) async {
    await pump(tester);
    await tester.longPress(chatRowAvatar('Squad Goals'));
    await tester.pumpAndSettle();
    expect(card, findsNothing);
    expect(find.byType(ChatListSelectionBar), findsOneWidget);
    expect(find.byType(SelectedChatMark), findsOneWidget);
    expect(haptics(), ['HapticFeedback.vibrate:null']);

    // While selecting, a long press on a row picks it as before.
    await tester.longPress(find.text('Harrison Young'));
    await tester.pumpAndSettle();
    expect(card, findsNothing);
    expect(find.byType(SelectedChatMark), findsNWidgets(2));

    await tester.tap(find.byTooltip('Clear selection'));
    await tester.pumpAndSettle();
    await tester.tap(chatRowAvatar('Squad Goals'));
    await tester.pumpAndSettle();
    expect(find.byType(ChatListSelectionBar), findsNothing);
    expect(router.state.uri.path, '/rooms/!grp:x');
    await finish(tester);
  });

  testWidgets('a tap on the avatar while selecting picks the chat', (
    tester,
  ) async {
    await pump(tester);
    await tester.longPress(chatRowAvatar('Squad Goals'));
    await tester.pumpAndSettle();
    await tester.tap(chatRowAvatar('Harrison Young'));
    await tester.pumpAndSettle();
    expect(find.byType(SelectedChatMark), findsNWidgets(2));
    expect(router.state.uri.path, '/rooms');
    await finish(tester);
  });

  testWidgets('a mouse long press selects instead of peeking', (tester) async {
    await pump(tester);
    final gesture = await tester.startGesture(
      tester.getCenter(find.text('Squad Goals')),
      kind: PointerDeviceKind.mouse,
    );
    await tester.pump(kLongPressTimeout + const Duration(milliseconds: 50));
    await gesture.up();
    await tester.pumpAndSettle();
    expect(card, findsNothing);
    expect(find.byType(ChatListSelectionBar), findsOneWidget);
    await finish(tester);
  });

  group('dragging the card down', () {
    final handle = find.byKey(const ValueKey('chat-peek-handle'));

    List<String> ticks() =>
        haptics().where((h) => h.endsWith('lightImpact')).toList();

    testWidgets('a short drag stretches the card and springs back', (
      tester,
    ) async {
      await pump(tester);
      await peek(tester, 'Harrison Young');
      final rest = tester.getRect(card);
      final gesture = await tester.startGesture(tester.getCenter(handle));
      for (var i = 0; i < 6; i++) {
        await gesture.moveBy(const Offset(0, 10));
        await tester.pump();
      }
      expect(tester.getRect(card).height, greaterThan(rest.height));
      await gesture.up();
      await tester.pumpAndSettle();
      expect(tester.getRect(card), rest);
      expect(card, findsOneWidget);
      expect(router.state.uri.path, '/rooms');
      expect(ticks(), isEmpty);
      await finish(tester);
    });

    testWidgets('a long drag opens the chat, with a tick at the threshold', (
      tester,
    ) async {
      await pump(tester);
      await peek(tester, 'Harrison Young');
      // Anywhere on the card, once the drag goes down.
      final gesture = await tester.startGesture(
        tester.getCenter(
          find.descendant(of: card, matching: find.text('Harrison Young')),
        ),
      );
      for (var i = 0; i < 30; i++) {
        await gesture.moveBy(const Offset(0, 20));
        await tester.pump();
      }
      expect(ticks(), hasLength(1));
      // Still a peek until the finger lets go.
      expect(router.state.uri.path, '/rooms');
      expect(harrison.calls, ['timeline']);
      await gesture.up();
      await tester.pumpAndSettle();
      expect(card, findsNothing);
      expect(router.state.uri.path, '/rooms/!imsg:x');
      // The peek read the timeline and marked nothing read; the chat does
      // that once it is open.
      expect(harrison.calls, ['timeline']);
      await finish(tester);
    });

    testWidgets('a fling down opens the chat however short', (tester) async {
      await pump(tester);
      await peek(tester, 'Harrison Young');
      await tester.fling(handle, const Offset(0, 60), 1500);
      await tester.pumpAndSettle();
      expect(card, findsNothing);
      expect(router.state.uri.path, '/rooms/!imsg:x');
      await finish(tester);
    });

    testWidgets('a drag up does nothing', (tester) async {
      await pump(tester);
      await peek(tester, 'Harrison Young');
      final rest = tester.getRect(card);
      await tester.drag(handle, const Offset(0, -200));
      await tester.pumpAndSettle();
      expect(tester.getRect(card), rest);
      expect(router.state.uri.path, '/rooms');
      await finish(tester);
    });
  });
}
