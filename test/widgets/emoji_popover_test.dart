// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

// ignore_for_file: depend_on_referenced_packages

import 'dart:convert';

import 'package:fluffychat/config/setting_keys.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pages/chat/chat.dart';
import 'package:fluffychat/pages/chat/chat_emoji_picker.dart';
import 'package:fluffychat/pages/chat/chat_input_row.dart';
import 'package:fluffychat/utils/platform_infos.dart';
import 'package:fluffychat/widgets/matrix.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../pages/chat_list/chat_list_fakes.dart';

class _Matrix extends FakeMatrix {
  _Matrix(super.fakeClient, super.prefs);

  @override
  bool get isMultiAccount => false;
}

/// The composer's emoji button opens Seam's picker as a popover on the
/// desktops and on a tablet showing two columns, anchored to the button,
/// and as the panel in the keyboard's place on a phone.
void main() {
  late FakeChatListClient client;
  late FakeChatListRoom room;

  setUp(() async {
    client = await setUpFakeChatList('emoji popover');
    // Typing would tell the (fake) server.
    await AppSettings.sendTypingNotifications.setItem(false);
    room = addFakeChat(client, '!grp:x', 'Squad Goals');
    // Nothing a data detector would turn into a chip.
    room.setMessages(['Pizza or tacos?', 'Tacos']);
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMessageHandler(
          'dev.flutter.pigeon.wakelock_plus_platform_interface.WakelockPlusApi.toggle',
          (_) async =>
              const StandardMessageCodec().encodeMessage(<Object?>[null]),
        );
  });

  tearDown(() async {
    PlatformInfos.debugOperatingSystem = null;
    await AppSettings.matrixFeatureOverrides.setItem('{}');
    await AppSettings.sendTypingNotifications.setItem(true);
    tearDownFakeChatList(client);
  });

  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 5; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)),
      );
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  /// The group open on [os] in a window [size], offering stickers when
  /// [stickers].
  Future<ChatController> open(
    WidgetTester tester, {
    required String os,
    Size size = const Size(1000, 800),
    bool stickers = false,
  }) async {
    PlatformInfos.debugOperatingSystem = os;
    await AppSettings.matrixFeatureOverrides.setItem(
      jsonEncode({if (stickers) 'customEmotes': 'show'}),
    );
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final prefs = await SharedPreferences.getInstance();
    final router = GoRouter(
      routes: [
        GoRoute(
          path: '/',
          builder: (_, _) => const Scaffold(body: Text('chat list')),
          routes: [
            GoRoute(
              path: 'chat',
              builder: (_, _) => ChatPage(roomId: room.id),
            ),
          ],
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
    await tester.pumpAndSettle();
    router.push('/chat');
    await settle(tester);
    return tester.state<ChatController>(find.byType(ChatPageWithRoom));
  }

  final button = find.byKey(const ValueKey('composer-emoji'));
  final popover = find.byKey(const ValueKey('emoji-popover'));

  /// The emoji button opens the popover: it is anchored there before the
  /// tap, so nothing else (a system picker) is opened.
  Future<void> openPopover(WidgetTester tester) async {
    expect(
      find.byKey(const ValueKey('emoji-popover-anchor')),
      findsOneWidget,
      reason: 'the button carries the popover',
    );
    await tester.tap(button);
    await settle(tester);
  }

  double panelHeight(WidgetTester tester) =>
      tester.getSize(find.byType(ChatEmojiPicker)).height;

  Rect pill(WidgetTester tester) => tester.getRect(
    find
        .descendant(
          of: find.byType(ChatComposer),
          matching: find.byType(Material),
        )
        .first,
  );

  Rect glyph(WidgetTester tester) =>
      tester.getRect(find.descendant(of: button, matching: find.byType(Icon)));

  group('the emoji button opens', () {
    for (final (os, size, stickers, what) in [
      ('windows', const Size(1000, 800), false, 'a Windows main window'),
      ('macos', const Size(1000, 800), false, 'a Mac main window'),
      ('windows', const Size(480, 720), false, 'a Windows chat window'),
      // Two columns, as an iPad in landscape has: the same rule, which
      // asks no more of the platform than that it is not a desktop. (An
      // iOS composer cannot be built here: the test host has no iOS spell
      // checker.)
      ('android', const Size(1024, 768), true, 'a tablet'),
    ]) {
      testWidgets('the popover in $what', (tester) async {
        await open(tester, os: os, size: size, stickers: stickers);
        expect(button, findsOneWidget);
        await openPopover(tester);
        expect(popover, findsOneWidget);
        expect(panelHeight(tester), 0, reason: 'no panel under the composer');
      });
    }

    {
      const os = 'android';
      testWidgets('the panel in the keyboard\'s place on a phone, as before', (
        tester,
      ) async {
        final chat = await open(
          tester,
          os: os,
          size: const Size(400, 800),
          stickers: true,
        );
        await tester.tap(button);
        await settle(tester);
        expect(chat.showEmojiPicker, isTrue);
        expect(popover, findsNothing);
        expect(panelHeight(tester), 400);
        // The button offers the keyboard back.
        expect(
          find.descendant(of: button, matching: find.byIcon(Icons.keyboard)),
          findsOneWidget,
        );
      });

      testWidgets('nothing on a phone without stickers, whose emoji are in '
          'the keyboard', (tester) async {
        await open(tester, os: os, size: const Size(400, 800));
        expect(button, findsNothing);
      });
    }
  });

  group('the popover', () {
    testWidgets('has its right edge on the emoji glyph\'s, 8 above the '
        'composer, 360 by 420', (tester) async {
      await open(tester, os: 'windows', size: const Size(1300, 820));
      await openPopover(tester);
      final rect = tester.getRect(popover);
      expect(rect.right, glyph(tester).right);
      expect(rect.bottom, pill(tester).top - 8);
      expect(rect.size, const Size(360, 420));
    });

    testWidgets('stays 12 inside a window too narrow for it', (tester) async {
      await open(tester, os: 'windows', size: const Size(320, 720));
      await openPopover(tester);
      final rect = tester.getRect(popover);
      expect(rect.left, 12);
      expect(rect.width, 320 - 24);
    });

    testWidgets('shows the button selected while it is open', (tester) async {
      await open(tester, os: 'windows');
      IconButton iconButton() => tester.widget<IconButton>(button);
      expect(iconButton().isSelected, isNot(isTrue));
      expect(
        find.descendant(
          of: button,
          matching: find.byIcon(Icons.add_reaction_outlined),
        ),
        findsOneWidget,
      );

      await openPopover(tester);
      expect(iconButton().isSelected, isTrue);
      final icon = tester.widget<Icon>(
        find.descendant(of: button, matching: find.byType(Icon)),
      );
      expect(icon.icon, Icons.add_reaction);
      final primary = Theme.of(tester.element(button)).colorScheme.primary;
      expect(
        tester
            .widget<IconTheme>(
              find
                  .ancestor(
                    of: find.byIcon(Icons.add_reaction),
                    matching: find.byType(IconTheme),
                  )
                  .first,
            )
            .data
            .color,
        primary,
      );
    });

    testWidgets('holds the Stickers tab when the chat offers stickers', (
      tester,
    ) async {
      await open(tester, os: 'windows', stickers: true);
      await openPopover(tester);
      final tabs = find.descendant(of: popover, matching: find.byType(Tab));
      expect(tabs, findsNWidgets(2));
      expect(
        find.descendant(of: popover, matching: find.text('Stickers')),
        findsOneWidget,
      );
    });

    testWidgets('takes focus from the composer, and Escape closes it and '
        'gives it back', (tester) async {
      final chat = await open(tester, os: 'windows');
      chat.inputFocus.requestFocus();
      await tester.pump();
      await openPopover(tester);
      expect(chat.inputFocus.hasFocus, isFalse);

      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await settle(tester);
      expect(popover, findsNothing);
      expect(chat.showEmojiPicker, isFalse);
      expect(chat.inputFocus.hasFocus, isTrue);
    });

    testWidgets('closes at a click in the composer, which has focus', (
      tester,
    ) async {
      final chat = await open(
        tester,
        os: 'windows',
        size: const Size(1300, 820),
      );
      await openPopover(tester);
      await tester.tap(
        find.descendant(
          of: find.byType(ChatComposer),
          matching: find.byType(EditableText),
        ),
      );
      await settle(tester);
      expect(popover, findsNothing);
      expect(chat.showEmojiPicker, isFalse);
      expect(chat.inputFocus.hasFocus, isTrue);
    });

    testWidgets('closes at a click on the timeline', (tester) async {
      final chat = await open(
        tester,
        os: 'windows',
        size: const Size(1300, 820),
      );
      await openPopover(tester);
      // Well clear of the popover. The timeline's text selection takes
      // focus there, as any click on it does.
      await tester.tapAt(const Offset(100, 200));
      await settle(tester);
      expect(popover, findsNothing);
      expect(chat.showEmojiPicker, isFalse);
    });

    testWidgets('closes at a second press of the button, and the composer '
        'has focus', (tester) async {
      final chat = await open(tester, os: 'windows');
      await openPopover(tester);
      await tester.tap(button);
      await settle(tester);
      expect(popover, findsNothing);
      expect(chat.showEmojiPicker, isFalse);
      expect(chat.inputFocus.hasFocus, isTrue);
    });

    testWidgets('puts a picked emoji in the composer and stays open', (
      tester,
    ) async {
      final chat = await open(tester, os: 'windows');
      await openPopover(tester);
      await tester.tap(
        find.descendant(of: popover, matching: find.byIcon(Icons.tag_faces)),
      );
      await settle(tester);
      await tester.tap(
        find.descendant(of: popover, matching: find.text('😀')).first,
      );
      await settle(tester);
      expect(chat.sendController.text, '😀');
      expect(popover, findsOneWidget);
    });
  });
}
