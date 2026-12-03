// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:emoji_picker_flutter/emoji_picker_flutter.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pages/chat/chat.dart';
import 'package:fluffychat/widgets/matrix.dart';
import 'package:flutter/gestures.dart';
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

/// The right-click menu's reactions go past the quick ones, to any emoji.
void main() {
  late FakeChatListClient client;

  setUp(() async {
    client = await setUpFakeChatList('message menu bridged');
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
  });

  tearDown(() => tearDownFakeChatList(client));

  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 6; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)),
      );
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  /// Opens a one-to-one chat with [partner], on Messenger through its
  /// bridge when [bridged], with a message from them.
  Future<(ChatController, FakeChatListRoom)> open(
    WidgetTester tester, {
    required bool bridged,
    Size size = const Size(1200, 900),
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final partner = bridged ? '@meta_1234:x' : '@alex:other.org';
    final room = addFakeChat(client, '!a:x', 'Alex', partner: partner);
    if (bridged) addFakeBridge(room, bot: '@metabot:x', network: 'Messenger');
    room.setMessages(['From Alex', 'From me'], partner: partner);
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
    return (tester.state<ChatController>(find.byType(ChatPageWithRoom)), room);
  }

  Future<void> rightClick(WidgetTester tester, String text) async {
    await tester.tapAt(
      tester.getCenter(find.text(text, findRichText: true)),
      buttons: kSecondaryButton,
      kind: PointerDeviceKind.mouse,
    );
    await settle(tester);
    // The reaction row overflows by a few pixels in the test font.
    tester.takeException();
  }

  testWidgets('the right-click menu reacts with any emoji', (tester) async {
    final (chat, room) = await open(tester, bridged: true);
    room.recordEvents = true;
    await rightClick(tester, 'From Alex');
    await tester.tap(find.byTooltip(L10n.of(chat.context).customReaction));
    await settle(tester);
    final picker = find.byType(EmojiPicker);
    expect(picker, findsOneWidget);
    // To the smileys, past the empty recents.
    await tester.tap(
      find.descendant(of: picker, matching: find.byIcon(Icons.tag_faces)),
    );
    await settle(tester);
    await tester.tap(
      find.descendant(of: picker, matching: find.text('😀')).first,
    );
    await settle(tester);
    expect(picker, findsNothing);
    final reaction = room.sentEvents.single.content;
    expect((reaction['m.relates_to'] as Map)['key'], '😀');
    expect(chat.selectedEvents, isEmpty);
  });
}
