// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pages/chat/chat.dart';
import 'package:fluffychat/pages/chat/events/liftable_bubble.dart';
import 'package:fluffychat/pages/chat/events/message.dart';
import 'package:fluffychat/utils/haptics.dart';
import 'package:fluffychat/widgets/matrix.dart';
import 'package:fluffychat/widgets/menu_row.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:matrix/matrix.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../pages/chat_list/chat_list_fakes.dart';

class _Matrix extends FakeMatrix {
  _Matrix(super.fakeClient, super.prefs);

  @override
  bool get isMultiAccount => false;
}

/// Counts the menus a long press opened.
class _Haptics extends Haptics {
  var menusOpened = 0;

  @override
  void messageMenuOpened() => menusOpened++;
}

/// A message's menu lifts its bubble over the dimmed chat, with the
/// reactions in a pill above it and the actions in a card below it. A right
/// click and a long press both open it, and neither selects the message;
/// its last action, Select, does. Shift+F10 and the Menu key open it from
/// the keyboard.
void main() {
  late FakeChatListClient client;
  late _Haptics haptics;
  final defaultHaptics = Haptics.instance;
  final copied = <String>[];

  setUp(() async {
    client = await setUpFakeChatList('message menu lift');
    haptics = Haptics.instance = _Haptics();
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMessageHandler(
      'dev.flutter.pigeon.wakelock_plus_platform_interface.WakelockPlusApi.toggle',
      (_) async => const StandardMessageCodec().encodeMessage(<Object?>[null]),
    );
    // Opening the chat disposes the audio players, which has no host here.
    messenger.setMockMethodCallHandler(
      const MethodChannel('com.ryanheise.just_audio.methods'),
      (call) async => <String, Object?>{},
    );
    copied.clear();
    messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') {
        copied.add((call.arguments as Map)['text'] as String);
      }
      return null;
    });
  });

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, null);
    Haptics.instance = defaultHaptics;
    tearDownFakeChatList(client);
  });

  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 6; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)),
      );
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  /// Opens a chat in a window of [size], asking for less motion when
  /// [reduceMotion]: First message and Third message from Alex, Second
  /// message and Mine from the user.
  Future<ChatController> open(
    WidgetTester tester, {
    Size size = const Size(1100, 800),
    bool reduceMotion = false,
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    if (reduceMotion) {
      tester.platformDispatcher.accessibilityFeaturesTestValue =
          const FakeAccessibilityFeatures(disableAnimations: true);
      addTearDown(
        tester.platformDispatcher.clearAccessibilityFeaturesTestValue,
      );
    }
    final room = addFakeChat(client, '!a:x', 'Alex', partner: '@alex:x');
    room.setMessages([
      'First message',
      'Second message',
      'Third message',
    ], partner: '@alex:x');
    room.timelineEvents!.add(
      Event(
        content: {'msgtype': 'm.text', 'body': 'Mine'},
        type: EventTypes.Message,
        eventId: r'$mine',
        senderId: client.userID!,
        originServerTs: DateTime.now(),
        room: room,
      ),
    );
    room.lastEvent = room.timelineEvents!.last;
    final prefs = await SharedPreferences.getInstance();
    final router = GoRouter(
      initialLocation: '/chat',
      routes: [
        GoRoute(
          path: '/chat',
          builder: (_, _) => ChatPage(roomId: room.id),
        ),
      ],
    );
    await tester.pumpWidget(
      Provider<MatrixState>.value(
        value: _Matrix(client, prefs),
        child: MaterialApp.router(
          localizationsDelegates: L10n.localizationsDelegates,
          supportedLocales: L10n.supportedLocales,
          routerConfig: router,
        ),
      ),
    );
    await settle(tester);
    return tester.state<ChatController>(find.byType(ChatPageWithRoom));
  }

  final menu = find.byKey(const ValueKey('message-menu'));
  final lifted = find.byKey(const ValueKey('message-menu-bubble'));
  final pill = find.byKey(const ValueKey('message-menu-pill'));
  final card = find.byKey(const ValueKey('message-menu-card'));

  Finder text(String body) => find.text(body, findRichText: true);

  LiftableBubbleState bubbleOf(WidgetTester tester, String body) =>
      tester.state<LiftableBubbleState>(
        find.ancestor(of: text(body), matching: find.byType(LiftableBubble)),
      );

  Future<void> rightClick(WidgetTester tester, String body) async {
    await tester.tapAt(
      tester.getCenter(text(body)),
      buttons: kSecondaryButton,
      kind: PointerDeviceKind.mouse,
    );
    await settle(tester);
  }

  testWidgets('a right click lifts the bubble over the scrim, the reactions '
      'above it and the actions below it, and checks nothing', (tester) async {
    final chat = await open(tester);
    final bubble = tester.getRect(
      find.ancestor(
        of: text('Third message'),
        matching: find.byType(LiftableBubble),
      ),
    );
    await rightClick(tester, 'Third message');

    expect(menu, findsOneWidget);
    expect(chat.selectedEvents, isEmpty);
    // The bubble in the chat hides while its picture stands in for it.
    expect(bubbleOf(tester, 'Third message').lifted, isTrue);
    final picture = tester.getRect(lifted);
    expect(picture.size, bubble.size);
    // Incoming: everything lines up with the bubble's left edge.
    expect(tester.getRect(pill).left, picture.left);
    expect(tester.getRect(pill).bottom, picture.top - 8);
    expect(tester.getRect(card).left, picture.left);
    expect(tester.getRect(card).top, picture.bottom + 8);
    // The same actions as before, in the same order, Select last.
    final l10n = L10n.of(chat.context);
    final rows = [
      l10n.reply,
      l10n.copyToClipboard,
      l10n.forward,
      l10n.messageInfo,
      l10n.select,
    ];
    final tops = [
      for (final row in rows)
        tester.getRect(find.descendant(of: card, matching: find.text(row))).top,
    ];
    expect(tops, orderedEquals([...tops]..sort()));
    expect(
      find.descendant(of: card, matching: find.text(l10n.select)),
      findsOneWidget,
    );
    expect(
      find.descendant(of: pill, matching: find.byTooltip(l10n.customReaction)),
      findsOneWidget,
    );
    expect(haptics.menusOpened, 0);
  });

  testWidgets('an outgoing bubble keeps its right edge, the pill and the '
      'card lined up with it', (tester) async {
    await open(tester);
    await rightClick(tester, 'Mine');
    final picture = tester.getRect(lifted);
    expect(tester.getRect(pill).right, picture.right);
    expect(tester.getRect(card).right, picture.right);
  });

  testWidgets('near the composer the bubble slides up for the card to fit '
      'in the window', (tester) async {
    await open(tester);
    final before = tester.getRect(text('Mine'));
    await rightClick(tester, 'Mine');
    expect(tester.getRect(lifted).top, lessThan(before.top));
    expect(tester.getRect(card).bottom, lessThanOrEqualTo(800 - 8));
  });

  testWidgets('a tap on the scrim puts the bubble back', (tester) async {
    final chat = await open(tester);
    await rightClick(tester, 'Second message');
    expect(menu, findsOneWidget);
    await tester.tapAt(const Offset(4, 4));
    await settle(tester);
    expect(menu, findsNothing);
    expect(bubbleOf(tester, 'Second message').lifted, isFalse);
    expect(chat.selectedEvents, isEmpty);
    expect(chat.messageMenuOpen, isFalse);
  });

  testWidgets('Escape closes the menu', (tester) async {
    await open(tester);
    await rightClick(tester, 'Second message');
    expect(menu, findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await settle(tester);
    expect(menu, findsNothing);
    expect(bubbleOf(tester, 'Second message').lifted, isFalse);
  });

  testWidgets('a long press opens the menu with its haptic, and Back closes '
      'it', (tester) async {
    final chat = await open(tester, size: const Size(412, 900));
    await tester.longPress(text('Second message'));
    await settle(tester);
    expect(menu, findsOneWidget);
    expect(chat.selectedEvents, isEmpty);
    expect(haptics.menusOpened, 1);

    await tester.binding.handlePopRoute();
    await settle(tester);
    expect(menu, findsNothing);
    expect(bubbleOf(tester, 'Second message').lifted, isFalse);
    // Back closed the menu, not the chat.
    expect(find.byType(ChatPageWithRoom), findsOneWidget);
  }, variant: TargetPlatformVariant.only(TargetPlatform.android));

  testWidgets('Select checks the message, which starts selection mode, and '
      'a tap on another message\'s check adds it', (tester) async {
    final chat = await open(tester, size: const Size(412, 900));
    await tester.longPress(text('Second message'));
    await settle(tester);
    await tester.tap(find.text(L10n.of(chat.context).select));
    await settle(tester);
    expect(menu, findsNothing);
    expect(chat.selectedEvents.map((e) => e.body), ['Second message']);
    expect(find.byIcon(Icons.check_circle), findsOneWidget);

    // In selection mode the checks take taps, as they did before.
    await tester.tap(
      find.descendant(
        of: find.ancestor(
          of: text('Third message'),
          matching: find.byType(Message),
        ),
        matching: find.byIcon(Icons.circle_outlined),
      ),
    );
    await settle(tester);
    expect(chat.selectedEvents.map((e) => e.body), [
      'Second message',
      'Third message',
    ]);
  }, variant: TargetPlatformVariant.only(TargetPlatform.android));

  testWidgets('a message checked already has no Select', (tester) async {
    final chat = await open(tester);
    chat.onSelectMessage(
      chat.timeline!.events.firstWhere((e) => e.body == 'First message'),
    );
    await settle(tester);
    final l10n = L10n.of(chat.context);
    await rightClick(tester, 'First message');
    expect(
      find.descendant(of: card, matching: find.text(l10n.select)),
      findsNothing,
    );
    await tester.tapAt(const Offset(4, 4));
    await settle(tester);
    await rightClick(tester, 'Second message');
    expect(
      find.descendant(of: card, matching: find.text(l10n.select)),
      findsOneWidget,
    );
  });

  /// Puts keyboard focus on the row of the message saying [body], as Tab
  /// would.
  Future<void> focusRow(WidgetTester tester, String body) async {
    final row = find
        .descendant(
          of: find.ancestor(of: text(body), matching: find.byType(Message)),
          matching: find.byWidgetPredicate(
            (w) => w is InkWell && w.onFocusChange != null,
          ),
        )
        .first;
    Focus.of(
      tester.element(
        find.descendant(of: row, matching: find.byType(MouseRegion)).first,
      ),
    ).requestFocus();
    await tester.pump();
  }

  /// The label of the menu row that has keyboard focus, if one has.
  String? focusedRow() {
    final item = FocusManager.instance.primaryFocus?.context
        ?.findAncestorWidgetOfExactType<PopupMenuItem<Object>>();
    return (item?.child as MenuRowContent?)?.label;
  }

  testWidgets('Shift+F10 on a focused message opens its menu with the first '
      'action focused, and the arrow keys move through the actions', (
    tester,
  ) async {
    final chat = await open(tester);
    final l10n = L10n.of(chat.context);
    await focusRow(tester, 'Third message');
    await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.f10);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
    await settle(tester);
    expect(menu, findsOneWidget);
    expect(bubbleOf(tester, 'Third message').lifted, isTrue);
    expect(chat.selectedEvents, isEmpty);
    expect(focusedRow(), l10n.reply);

    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pump();
    expect(focusedRow(), l10n.replyInThread);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pump();
    expect(focusedRow(), l10n.copyToClipboard);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
    await tester.pump();
    expect(focusedRow(), l10n.replyInThread);

    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await settle(tester);
    expect(menu, findsNothing);
  });

  testWidgets('the Menu key opens it too, and Enter runs the focused '
      'action', (tester) async {
    final chat = await open(tester);
    await focusRow(tester, 'Third message');
    await tester.sendKeyEvent(LogicalKeyboardKey.contextMenu);
    await settle(tester);
    expect(menu, findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pump();
    expect(focusedRow(), L10n.of(chat.context).copyToClipboard);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await settle(tester);
    expect(menu, findsNothing);
    expect(copied, ['Third message']);
  });

  testWidgets('a right click leaves the actions unfocused', (tester) async {
    await open(tester);
    await rightClick(tester, 'Third message');
    expect(focusedRow(), isNull);
  });

  testWidgets('Report is offered on someone else\'s message, not on the '
      'user\'s own', (tester) async {
    final chat = await open(tester);
    final report = find.descendant(
      of: card,
      matching: find.text(L10n.of(chat.context).reportMessage),
    );
    await rightClick(tester, 'Mine');
    expect(card, findsOneWidget);
    expect(report, findsNothing);
    await tester.tapAt(const Offset(4, 4));
    await settle(tester);
    await rightClick(tester, 'Second message');
    expect(report, findsNothing);
    await tester.tapAt(const Offset(4, 4));
    await settle(tester);
    await rightClick(tester, 'Third message');
    expect(report, findsOneWidget);
  });

  testWidgets('with less motion the menu opens at once, the bubble already '
      'in its place', (tester) async {
    await open(tester, reduceMotion: true);
    await tester.tapAt(
      tester.getCenter(text('Mine')),
      buttons: kSecondaryButton,
      kind: PointerDeviceKind.mouse,
    );
    // The frame that finishes painting the bubble, then the menu's first.
    await tester.pump();
    await tester.pump();
    expect(menu, findsOneWidget);
    final first = tester.getRect(lifted);
    await settle(tester);
    expect(tester.getRect(lifted), first);

    await tester.tapAt(const Offset(4, 4));
    await tester.pump();
    await tester.pump();
    expect(menu, findsNothing);
    expect(bubbleOf(tester, 'Mine').lifted, isFalse);
  });
}
