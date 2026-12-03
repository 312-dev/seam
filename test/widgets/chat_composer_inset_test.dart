// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

// ignore_for_file: depend_on_referenced_packages

import 'package:cross_file/cross_file.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pages/chat/chat.dart';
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

/// The timeline leaves room at its bottom for the composer as tall as the
/// composer is, whatever made it that tall: a draft of several lines put
/// back when the chat opens, lines typed, a reply bar or staged files. The
/// newest message then sits above the composer, not behind it.
void main() {
  late FakeChatListClient client;
  late FakeChatListRoom room;
  const newest = 'The newest message, from Gray';

  setUp(() async {
    client = await setUpFakeChatList('chat composer inset');
    room = addFakeChat(client, '!gray:x', 'Gray Adams', partner: '@gray:x');
    room.setMessages([
      for (var i = 0; i < 12; i++) 'Message $i',
      newest,
    ], partner: '@gray:x');
    // The chat page keeps the screen on while it is open.
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMessageHandler(
          'dev.flutter.pigeon.wakelock_plus_platform_interface.WakelockPlusApi.toggle',
          (_) async =>
              const StandardMessageCodec().encodeMessage(<Object?>[null]),
        );
  });

  tearDown(() => tearDownFakeChatList(client));

  /// Lets the database and the timeline catch up.
  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 6; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)),
      );
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  /// Opens the chat, on a phone, with [draft] kept for it.
  Future<ChatController> open(WidgetTester tester, {String? draft}) async {
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 2.625;
    addTearDown(tester.view.reset);
    final prefs = await SharedPreferences.getInstance();
    if (draft != null) await prefs.setString('draft_${room.id}', draft);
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

  /// The newest message sits wholly above the composer, at the bottom of
  /// the chat, and the timeline is padded by the composer's own height.
  void expectNewestAboveComposer(WidgetTester tester, ChatController chat) {
    expect(chat.scrollController.position.pixels, 0, reason: 'at the bottom');
    final composer = tester.getRect(find.byKey(chat.inputBarKey));
    final message = tester.getRect(find.text(newest, findRichText: true));
    expect(message.bottom, lessThanOrEqualTo(composer.top));
    expect(chat.inputBarHeight.value, composer.height);
  }

  testWidgets('a draft of several lines put back when the chat opens', (
    tester,
  ) async {
    final chat = await open(
      tester,
      draft: 'Okay so the plan\nis this,\nafter work\nwe meet up',
    );
    expect(chat.sendController.text, contains('we meet up'));
    expectNewestAboveComposer(tester, chat);
  });

  testWidgets('lines typed into the composer', (tester) async {
    final chat = await open(tester);
    expectNewestAboveComposer(tester, chat);
    chat.sendController.text = 'one\ntwo\nthree\nfour';
    await settle(tester);
    expectNewestAboveComposer(tester, chat);
  });

  testWidgets('a reply bar over the composer', (tester) async {
    final chat = await open(tester, draft: 'Okay\nso');
    // An older message, so the newest is not quoted in the bar too.
    chat.replyAction(replyTo: chat.timeline!.events[4]);
    await settle(tester);
    expectNewestAboveComposer(tester, chat);
  });

  testWidgets('files staged in the composer', (tester) async {
    final chat = await open(tester, draft: 'Okay\nso');
    chat.addPendingAttachments([
      XFile.fromData(Uint8List(16), name: 'notes.txt', mimeType: 'text/plain'),
    ]);
    await settle(tester);
    expectNewestAboveComposer(tester, chat);
  });
}
