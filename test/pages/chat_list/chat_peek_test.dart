// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

// ignore_for_file: depend_on_referenced_packages

import 'package:fluffychat/config/themes.dart';
import 'package:fluffychat/pages/chat_list/chat_list_selection.dart';
import 'package:fluffychat/utils/merged_contacts/network_colors.dart';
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

  /// Puts a finger on [target] and sends the deep press it turns into,
  /// leaving the finger down.
  Future<TestGesture> pressFirmly(WidgetTester tester, Finder target) async {
    final at = tester.getCenter(target);
    final gesture = await tester.startGesture(at);
    await tester.pump(const Duration(milliseconds: 150));
    await sendFirmPress(tester, at);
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
    /// A touch on the row of [name] whose pressure goes through [samples],
    /// (time in ms, pressure), the first being the finger going down. Time
    /// in the events only; the test clock does not run.
    Future<void> touch(
      WidgetTester tester,
      String name,
      List<(int, double)> samples,
    ) async {
      final at = tester.getCenter(find.text(name));
      for (final (i, (ms, pressure)) in samples.indexed) {
        final time = Duration(milliseconds: ms);
        await tester.sendEventToBinding(
          i == 0
              ? PointerDownEvent(
                  pointer: 9,
                  position: at,
                  timeStamp: time,
                  pressure: pressure,
                  pressureMin: 0,
                )
              : PointerMoveEvent(
                  pointer: 9,
                  position: at,
                  timeStamp: time,
                  pressure: pressure,
                  pressureMin: 0,
                ),
        );
        await tester.pump();
      }
    }

    Future<void> lift(WidgetTester tester) async {
      await tester.sendEventToBinding(
        PointerUpEvent(
          pointer: 9,
          position: tester.getCenter(find.byType(Scaffold).first),
        ),
      );
      await tester.pumpAndSettle();
    }

    testWidgets('a touch whose pressure rises past 175/255 peeks, even '
        'where the deep press never fires', (tester) async {
      await pump(tester);
      await touch(tester, 'Harrison Young', [
        (0, 0.3),
        (150, 0.55),
        (250, 0.75),
      ]);
      await tester.pumpAndSettle();
      expect(card, findsOneWidget);
      expect(find.byType(SelectedChatMark), findsNothing);
      await lift(tester);
      expect(card, findsOneWidget);
      expect(router.state.uri.path, '/rooms');
      expect(haptics(), [
        'HapticFeedback.vibrate:HapticFeedbackType.heavyImpact',
      ]);
      await finish(tester);
    });

    testWidgets('a touch that stays under it peeks nothing', (tester) async {
      await pump(tester);
      await touch(tester, 'Harrison Young', [
        (0, 0.3),
        (150, 0.5),
        (300, 0.62),
      ]);
      await tester.pumpAndSettle();
      expect(card, findsNothing);
      await lift(tester);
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
    for (final label in ['Pin', 'Mute chat', 'Mark as unread', 'Leave']) {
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

    final mute = find.descendant(of: menu, matching: find.text('Mute chat'));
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
