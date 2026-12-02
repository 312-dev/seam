// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

// ignore_for_file: depend_on_referenced_packages

import 'dart:async';
import 'dart:ui' as ui;

import 'package:fluffychat/config/setting_keys.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pages/chat/chat.dart';
import 'package:fluffychat/pages/chat/chat_input_row.dart';
import 'package:fluffychat/utils/android_spell_check.dart';
import 'package:fluffychat/utils/platform_infos.dart';
import 'package:fluffychat/widgets/matrix.dart';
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

/// Android's key code for Enter, KEYCODE_ENTER.
const _keycodeEnter = 66;

/// On an Android phone or an iPad, where Send on enter starts off, a
/// physical keyboard's Enter sends and Shift+Enter starts a new line, while
/// the on-screen keyboard's Enter keeps following Send on enter.
void main() {
  late FakeChatListClient client;
  late FakeChatListRoom room;

  setUp(() async {
    client = await setUpFakeChatList('chat physical enter');
    room = addFakeChat(client, '!grp:x', 'Squad Goals');
    room.recordTexts = true;
    // A phone's defaults: Send on enter is stored off on first start.
    await AppSettings.sendOnEnter.setItem(false);
    await AppSettings.store.remove(AppSettings.physicalKeyboardEnterSends.key);
    // Typing would tell a server the fake client has none of.
    await AppSettings.sendTypingNotifications.setItem(false);
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMessageHandler(
          'dev.flutter.pigeon.wakelock_plus_platform_interface.WakelockPlusApi.toggle',
          (_) async =>
              const StandardMessageCodec().encodeMessage(<Object?>[null]),
        );
    // The composer spell checks on a phone: through Seam's channel on
    // Android, and through the system's on iOS. Neither finds a typo here.
    final binding = TestDefaultBinaryMessengerBinding.instance;
    binding.defaultBinaryMessenger
      ..setMockMethodCallHandler(
        const MethodChannel(AndroidSpellCheckService.channelName),
        (_) async => <Object?>[],
      )
      ..setMockMethodCallHandler(SystemChannels.spellCheck, (_) async => null);
    TestWidgetsFlutterBinding
            .instance
            .platformDispatcher
            .nativeSpellCheckServiceDefinedTestValue =
        true;
  });

  tearDown(() {
    PlatformInfos.debugOperatingSystem = null;
    final binding = TestDefaultBinaryMessengerBinding.instance;
    binding.defaultBinaryMessenger
      ..setMockMethodCallHandler(
        const MethodChannel(AndroidSpellCheckService.channelName),
        null,
      )
      ..setMockMethodCallHandler(SystemChannels.spellCheck, null);
    TestWidgetsFlutterBinding.instance.platformDispatcher
        .clearNativeSpellCheckServiceDefined();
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

  /// Opens the group, holding a message from Drew and one of the user's,
  /// with the composer focused.
  Future<ChatController> open(WidgetTester tester) async {
    tester.view.physicalSize = const Size(1000, 800);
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
    await tester.runAsync(
      () => client.handleSync(
        SyncUpdate(
          nextBatch: 'b1',
          rooms: RoomsUpdate(
            join: {
              room.id: JoinedRoomUpdate(
                timeline: TimelineUpdate(
                  events: [
                    MatrixEvent(
                      type: EventTypes.Message,
                      content: {'msgtype': 'm.text', 'body': 'Eat their bones'},
                      senderId: '@drew:x',
                      eventId: r'$bones',
                      originServerTs: DateTime(2026, 11, 27, 9),
                    ),
                    MatrixEvent(
                      type: EventTypes.Message,
                      content: {'msgtype': 'm.text', 'body': 'See you at 9'},
                      senderId: '@me:x',
                      eventId: r'$mine',
                      originServerTs: DateTime(2026, 11, 27, 9, 5),
                    ),
                  ],
                ),
              ),
            },
          ),
        ),
      ),
    );
    await settle(tester);
    final chat = tester.state<ChatController>(find.byType(ChatPageWithRoom));
    chat.inputFocus.requestFocus();
    await tester.pump();
    expect(chat.inputFocus.hasFocus, isTrue);
    return chat;
  }

  /// Puts [text] in the composer with the cursor at its end, as typing it
  /// would.
  void type(ChatController chat, String text) {
    chat.sendController.value = TextEditingValue(
      text: text,
      selection: TextSelection.collapsed(offset: text.length),
    );
  }

  /// A key as a physical keyboard gives it: Android hands Flutter the
  /// key's scan code, which the engine maps to the USB HID key.
  Future<bool> Function(bool down) physical(LogicalKeyboardKey key) =>
      (down) => down
      ? simulateKeyDownEvent(key, platform: 'android')
      : simulateKeyUpEvent(key, platform: 'android');

  /// Enter from an on-screen keyboard that sends it as a key event, as
  /// InputMethodService.sendKeyChar('\n') does through sendDownUpKeyEvents in
  /// a field with no Enter action, such as the composer: no scan code, the
  /// virtual keyboard's device ID (-1), FLAG_SOFT_KEYBOARD |
  /// FLAG_KEEP_TOUCH_MODE. The engine keys it by its key code in the Android
  /// plane (KeyEmbedderResponder.getPhysicalKey) and sends the same key on
  /// the legacy channel.
  Future<bool> onScreenEnter(bool down) async {
    // The way in the engine uses, as simulateKeyDownEvent does; the
    // simulator itself cannot send a key with no scan code.
    // ignore: deprecated_member_use
    final byKeyData = ServicesBinding.instance.keyEventManager.handleKeyData(
      ui.KeyData(
        type: down ? ui.KeyEventType.down : ui.KeyEventType.up,
        physical: LogicalKeyboardKey.androidPlane | _keycodeEnter,
        logical: LogicalKeyboardKey.enter.keyId,
        timeStamp: Duration.zero,
        character: down ? '\n' : null,
        synthesized: false,
      ),
    );
    final handled = Completer<bool>();
    await TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .handlePlatformMessage(
          SystemChannels.keyEvent.name,
          SystemChannels.keyEvent.codec.encodeMessage(<String, Object?>{
            'type': down ? 'keydown' : 'keyup',
            'keymap': 'android',
            'keyCode': _keycodeEnter,
            'scanCode': 0,
            'codePoint': 10,
            'plainCodePoint': 10,
            'metaState': 0,
            'deviceId': -1,
            'flags': 0x6,
          }),
          (data) => handled.complete(
            data != null &&
                (SystemChannels.keyEvent.codec.decodeMessage(data)
                        as Map)['handled'] ==
                    true,
          ),
        );
    return await handled.future || byKeyData;
  }

  /// Presses and releases a key, then does what Android's engine does with
  /// a key the app left alone: types its character, here a line break, into
  /// the focused field (InputConnectionAdaptor.handleKeyEvent). Returns
  /// whether the app took the key.
  Future<bool> press(
    WidgetTester tester,
    ChatController chat,
    Future<bool> Function(bool down) key,
  ) async {
    final handled = await key(true);
    if (!handled) {
      final value = chat.sendController.value;
      chat.sendController.value = value.replaced(value.selection, '\n');
    }
    await key(false);
    await settle(tester);
    return handled;
  }

  Future<bool> withShift(
    WidgetTester tester,
    Future<bool> Function() press,
  ) async {
    await simulateKeyDownEvent(
      LogicalKeyboardKey.shiftLeft,
      platform: 'android',
    );
    final handled = await press();
    await simulateKeyUpEvent(LogicalKeyboardKey.shiftLeft, platform: 'android');
    return handled;
  }

  group('on Android', () {
    setUp(() => PlatformInfos.debugOperatingSystem = 'android');

    testWidgets('a physical keyboard\'s Enter sends', (tester) async {
      final chat = await open(tester);
      type(chat, 'On my way');
      expect(
        await press(tester, chat, physical(LogicalKeyboardKey.enter)),
        isTrue,
      );
      expect(room.sentTexts.map((m) => m.text), ['On my way']);
      expect(chat.sendController.text, isEmpty);
    });

    testWidgets('a physical keyboard\'s number pad Enter sends', (
      tester,
    ) async {
      final chat = await open(tester);
      type(chat, 'On my way');
      expect(
        await press(tester, chat, physical(LogicalKeyboardKey.numpadEnter)),
        isTrue,
      );
      expect(room.sentTexts.map((m) => m.text), ['On my way']);
    });

    testWidgets('Shift+Enter on a physical keyboard starts a new line', (
      tester,
    ) async {
      final chat = await open(tester);
      type(chat, 'Milk');
      final handled = await withShift(
        tester,
        () => press(tester, chat, physical(LogicalKeyboardKey.enter)),
      );
      expect(handled, isFalse);
      expect(chat.sendController.text, 'Milk\n');
      expect(room.sentTexts, isEmpty);
    });

    testWidgets('Shift+Enter on a physical keyboard continues a list', (
      tester,
    ) async {
      final chat = await open(tester);
      type(chat, '- Milk');
      await withShift(
        tester,
        () => press(tester, chat, physical(LogicalKeyboardKey.enter)),
      );
      expect(chat.sendController.text, '- Milk\n- ');
      expect(room.sentTexts, isEmpty);
    });

    testWidgets('a physical keyboard\'s Enter saves an edit', (tester) async {
      final chat = await open(tester);
      final mine = chat.timeline!.events.firstWhere(
        (event) => event.eventId == r'$mine',
      );
      chat.onSelectMessage(mine);
      chat.editSelectedEventAction();
      await settle(tester);
      expect(chat.editEvent?.eventId, r'$mine');
      type(chat, 'See you at 10');

      await press(tester, chat, physical(LogicalKeyboardKey.enter));
      expect(room.sentTexts, [(text: 'See you at 10', editEventId: r'$mine')]);
      expect(chat.editEvent, isNull);
    });

    testWidgets('Enter picks the highlighted suggestion and sends nothing', (
      tester,
    ) async {
      await AppSettings.emojiSuggestions.setItem(true);
      addTearDown(() => AppSettings.emojiSuggestions.setItem(false));
      final chat = await open(tester);
      await tester.enterText(
        find.descendant(
          of: find.byType(ChatComposer),
          matching: find.byType(TextField),
        ),
        'brb :dro',
      );
      await tester.pumpAndSettle();
      expect(chat.composerSuggestions.open, isTrue);

      expect(
        await press(tester, chat, physical(LogicalKeyboardKey.enter)),
        isTrue,
      );
      expect(chat.composerSuggestions.open, isFalse);
      expect(chat.sendController.text, startsWith('brb '));
      expect(chat.sendController.text, isNot(contains(':dro')));
      expect(room.sentTexts, isEmpty);
    });

    testWidgets('with its switch off, a physical keyboard\'s Enter starts a '
        'new line', (tester) async {
      await AppSettings.physicalKeyboardEnterSends.setItem(false);
      final chat = await open(tester);
      type(chat, 'Milk');
      expect(
        await press(tester, chat, physical(LogicalKeyboardKey.enter)),
        isFalse,
      );
      expect(chat.sendController.text, 'Milk\n');
      expect(room.sentTexts, isEmpty);
    });

    testWidgets('Send on enter does not decide for a physical keyboard', (
      tester,
    ) async {
      await AppSettings.sendOnEnter.setItem(true);
      await AppSettings.physicalKeyboardEnterSends.setItem(false);
      final chat = await open(tester);
      type(chat, 'Milk');
      await press(tester, chat, physical(LogicalKeyboardKey.enter));
      expect(chat.sendController.text, 'Milk\n');
      expect(room.sentTexts, isEmpty);
    });

    testWidgets('the on-screen keyboard\'s Enter key event starts a new line', (
      tester,
    ) async {
      final chat = await open(tester);
      type(chat, 'Milk');
      expect(await press(tester, chat, onScreenEnter), isFalse);
      expect(chat.sendController.text, 'Milk\n');
      expect(room.sentTexts, isEmpty);
    });

    testWidgets('the on-screen keyboard\'s Enter key event sends with Send '
        'on enter on', (tester) async {
      await AppSettings.sendOnEnter.setItem(true);
      final chat = await open(tester);
      type(chat, 'On my way');
      expect(await press(tester, chat, onScreenEnter), isTrue);
      expect(room.sentTexts.map((m) => m.text), ['On my way']);
    });

    testWidgets('a line break the on-screen keyboard types stays', (
      tester,
    ) async {
      final chat = await open(tester);
      await tester.enterText(
        find.descendant(
          of: find.byType(ChatComposer),
          matching: find.byType(TextField),
        ),
        'Milk\n',
      );
      await settle(tester);
      expect(chat.sendController.text, 'Milk\n');
      expect(room.sentTexts, isEmpty);
    });
  });

  // iOS hands Flutter a key event only for a hardware keyboard (a UIPress,
  // keyed by its USB HID usage); the on-screen keyboard's Return reaches
  // the text field as typed text and never as a key event.
  group('on iOS', () {
    setUp(() => PlatformInfos.debugOperatingSystem = 'ios');

    Future<bool> Function(bool down) hardware(LogicalKeyboardKey key) =>
        (down) => down
        ? simulateKeyDownEvent(key, platform: 'ios')
        : simulateKeyUpEvent(key, platform: 'ios');

    /// Presses and releases a hardware key, then does what UIKit does with a
    /// Return the app left alone: types a line break, which Flutter's text
    /// input turns into the field's text input action when it has one other
    /// than a new line (FlutterTextInputView's
    /// shouldChangeTextInRange:replacementText:). Returns whether the app
    /// took the key.
    Future<bool> pressReturn(
      WidgetTester tester,
      ChatController chat,
      Future<bool> Function(bool down) key,
    ) async {
      final handled = await key(true);
      if (!handled) {
        final field = tester.widget<TextField>(
          find.descendant(
            of: find.byType(ChatComposer),
            matching: find.byType(TextField),
          ),
        );
        final action = field.textInputAction;
        if (action == null || action == TextInputAction.newline) {
          final value = chat.sendController.value;
          chat.sendController.value = value.replaced(value.selection, '\n');
        } else {
          field.onSubmitted?.call(chat.sendController.text);
        }
      }
      await key(false);
      await settle(tester);
      return handled;
    }

    testWidgets('a hardware keyboard\'s Enter sends', (tester) async {
      final chat = await open(tester);
      type(chat, 'On my way');
      expect(
        await pressReturn(tester, chat, hardware(LogicalKeyboardKey.enter)),
        isTrue,
      );
      expect(room.sentTexts.map((m) => m.text), ['On my way']);
      expect(chat.sendController.text, isEmpty);
    });

    testWidgets('a hardware keyboard\'s number pad Enter sends', (
      tester,
    ) async {
      final chat = await open(tester);
      type(chat, 'On my way');
      expect(
        await pressReturn(
          tester,
          chat,
          hardware(LogicalKeyboardKey.numpadEnter),
        ),
        isTrue,
      );
      expect(room.sentTexts.map((m) => m.text), ['On my way']);
    });

    testWidgets('Shift+Enter on a hardware keyboard starts a new line', (
      tester,
    ) async {
      final chat = await open(tester);
      type(chat, 'Milk');
      await simulateKeyDownEvent(LogicalKeyboardKey.shiftLeft, platform: 'ios');
      await pressReturn(tester, chat, hardware(LogicalKeyboardKey.enter));
      await simulateKeyUpEvent(LogicalKeyboardKey.shiftLeft, platform: 'ios');
      expect(chat.sendController.text, 'Milk\n');
      expect(room.sentTexts, isEmpty);
    });

    testWidgets('with its switch off, a hardware keyboard\'s Enter starts a '
        'new line', (tester) async {
      await AppSettings.physicalKeyboardEnterSends.setItem(false);
      final chat = await open(tester);
      type(chat, 'Milk');
      await pressReturn(tester, chat, hardware(LogicalKeyboardKey.enter));
      expect(chat.sendController.text, 'Milk\n');
      expect(room.sentTexts, isEmpty);
    });

    // Send on enter gives the composer the send action, which UIKit gives a
    // hardware Return the app leaves alone.
    testWidgets('Send on enter does not decide for a hardware keyboard', (
      tester,
    ) async {
      await AppSettings.sendOnEnter.setItem(true);
      await AppSettings.physicalKeyboardEnterSends.setItem(false);
      final chat = await open(tester);
      type(chat, 'Milk');
      await pressReturn(tester, chat, hardware(LogicalKeyboardKey.enter));
      expect(chat.sendController.text, 'Milk\n');
      expect(room.sentTexts, isEmpty);
    });

    testWidgets('with Send on enter on, Shift+Enter on a hardware keyboard '
        'starts a new line', (tester) async {
      await AppSettings.sendOnEnter.setItem(true);
      final chat = await open(tester);
      type(chat, 'Milk');
      await simulateKeyDownEvent(LogicalKeyboardKey.shiftLeft, platform: 'ios');
      await pressReturn(tester, chat, hardware(LogicalKeyboardKey.enter));
      await simulateKeyUpEvent(LogicalKeyboardKey.shiftLeft, platform: 'ios');
      expect(chat.sendController.text, 'Milk\n');
      expect(room.sentTexts, isEmpty);
    });

    testWidgets('with Send on enter on and its switch off, an empty list '
        'item ends the list without sending', (tester) async {
      await AppSettings.sendOnEnter.setItem(true);
      await AppSettings.physicalKeyboardEnterSends.setItem(false);
      final chat = await open(tester);
      type(chat, '- Milk\n- ');
      await pressReturn(tester, chat, hardware(LogicalKeyboardKey.enter));
      expect(room.sentTexts, isEmpty);
    });
  });

  group('on macOS', () {
    setUp(() => PlatformInfos.debugOperatingSystem = 'macos');

    testWidgets('the number pad Enter sends, as Enter does, with Send on '
        'enter on', (tester) async {
      await AppSettings.sendOnEnter.setItem(true);
      final chat = await open(tester);
      type(chat, 'On my way');
      expect(
        await press(tester, chat, physical(LogicalKeyboardKey.numpadEnter)),
        isTrue,
      );
      expect(room.sentTexts.map((m) => m.text), ['On my way']);
    });

    testWidgets('Enter starts a new line with Send on enter off', (
      tester,
    ) async {
      final chat = await open(tester);
      type(chat, 'Milk');
      expect(
        await press(tester, chat, physical(LogicalKeyboardKey.enter)),
        isFalse,
      );
      expect(chat.sendController.text, 'Milk\n');
      expect(room.sentTexts, isEmpty);
    });
  });
}
