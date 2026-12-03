// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pages/chat/chat.dart';
import 'package:fluffychat/widgets/matrix.dart';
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

/// A right click on a message opens that message's menu and checks nothing:
/// the chat does not go into selection mode, and in selection mode the
/// selection stays as it was while the menu's actions run on the message
/// clicked.
void main() {
  late FakeChatListClient client;
  final copied = <String>[];

  setUp(() async {
    client = await setUpFakeChatList('message right click');
    copied.clear();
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

  Future<ChatController> open(WidgetTester tester) async {
    tester.view.physicalSize = const Size(1200, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final room = addFakeChat(client, '!a:x', 'Alex', partner: '@alex:x');
    room.setMessages(['First message', 'Second message'], partner: '@alex:x');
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

  Event eventSaying(ChatController chat, String body) =>
      chat.timeline!.events.firstWhere((event) => event.body == body);

  final menu = find.byWidgetPredicate(
    (w) => w.runtimeType.toString() == '_PopupMenu<Object>',
  );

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

  Future<void> dismissMenu(WidgetTester tester) async {
    await tester.tapAt(const Offset(4, 4));
    await settle(tester);
  }

  testWidgets('a right click opens the menu and checks nothing', (
    tester,
  ) async {
    final chat = await open(tester);
    await rightClick(tester, 'Second message');
    expect(menu, findsOneWidget);
    expect(chat.selectedEvents, isEmpty);
    await dismissMenu(tester);
    expect(menu, findsNothing);
    expect(chat.selectedEvents, isEmpty);
  });

  testWidgets('in selection mode a right click leaves the selection as it '
      'was', (tester) async {
    final chat = await open(tester);
    final first = eventSaying(chat, 'First message');
    chat.onSelectMessage(first);
    await settle(tester);
    expect(chat.selectedEvents, [first]);

    await rightClick(tester, 'Second message');
    expect(menu, findsOneWidget);
    expect(chat.selectedEvents, [first]);
    await dismissMenu(tester);
    expect(chat.selectedEvents, [first]);
  });

  testWidgets('the menu acts on the message clicked, not the selection', (
    tester,
  ) async {
    final chat = await open(tester);
    final first = eventSaying(chat, 'First message');
    chat.onSelectMessage(first);
    await settle(tester);

    await rightClick(tester, 'Second message');
    await tester.tap(find.text(L10n.of(chat.context).copyToClipboard));
    await settle(tester);
    expect(copied, ['Second message']);
    expect(chat.selectedEvents, [first]);
  });

  testWidgets('copying from the menu outside selection mode stays out of it', (
    tester,
  ) async {
    final chat = await open(tester);
    await rightClick(tester, 'First message');
    await tester.tap(find.text(L10n.of(chat.context).copyToClipboard));
    await settle(tester);
    expect(copied, ['First message']);
    expect(chat.selectedEvents, isEmpty);
  });
}
