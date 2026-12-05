// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pages/chat/chat.dart';
import 'package:fluffychat/utils/send_queue.dart';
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

/// A message the server has not accepted has a short menu: nothing that
/// needs the server's event (reactions, Reply, Reply in thread, Forward,
/// Info, Select), only what can be done with it here (docs/send-order.md).
void main() {
  late FakeChatListClient client;

  setUp(() async {
    client = await setUpFakeChatList('unsent message menu');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMessageHandler(
      'dev.flutter.pigeon.wakelock_plus_platform_interface.WakelockPlusApi.toggle',
      (_) async => const StandardMessageCodec().encodeMessage(<Object?>[null]),
    );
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

  /// Opens a chat whose last message is the user's [body], in [status].
  Future<(ChatController, FakeChatListRoom)> open(
    WidgetTester tester,
    String body,
    EventStatus status,
  ) async {
    tester.view.physicalSize = const Size(1200, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final room = addFakeChat(client, '!a:x', 'Alex', partner: '@alex:x');
    room.setMessages(['From Alex'], partner: '@alex:x');
    final txid = 'txn-$body';
    room.timelineEvents = [
      ...room.timelineEvents!,
      Event(
        content: {'msgtype': MessageTypes.Text, 'body': body},
        type: EventTypes.Message,
        eventId: status.isSent ? '\$$body' : txid,
        senderId: client.userID!,
        originServerTs: DateTime.now(),
        status: status,
        unsigned: status.isSent ? null : {'transaction_id': txid},
        room: room,
      ),
    ];
    room
      ..recordEvents = true
      ..recordTexts = true;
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
      tester.getCenter(find.text(text, findRichText: true).last),
      buttons: kSecondaryButton,
      kind: PointerDeviceKind.mouse,
    );
    await settle(tester);
  }

  /// Expects the menu open to leave out everything that needs the server's
  /// event.
  void expectNoServerActions(L10n l10n) {
    expect(find.byTooltip(l10n.addReaction), findsNothing, reason: 'pill');
    for (final label in [
      l10n.reply,
      l10n.replyInThread,
      l10n.forward,
      l10n.info,
      l10n.select,
    ]) {
      expect(find.text(label), findsNothing, reason: label);
    }
  }

  testWidgets('a failed message offers Try again, Copy and Delete only', (
    tester,
  ) async {
    final (chat, _) = await open(tester, 'Oops', EventStatus.error);
    final l10n = L10n.of(chat.context);
    await rightClick(tester, 'Oops');
    expectNoServerActions(l10n);
    expect(find.text(l10n.tryAgain), findsOneWidget);
    expect(find.text(l10n.copyToClipboard), findsOneWidget);
    expect(find.text(l10n.delete), findsOneWidget);
  });

  testWidgets('a queued message offers Cancel sending and Copy only', (
    tester,
  ) async {
    final (chat, room) = await open(tester, 'Later', EventStatus.sending);
    final queue = SendQueue.of(room);
    queue.enqueue('txn-earlier');
    queue.enqueue('txn-Later');
    final l10n = L10n.of(chat.context);
    await rightClick(tester, 'Later');
    expectNoServerActions(l10n);
    expect(find.text(l10n.cancelSending), findsOneWidget);
    expect(find.text(l10n.copyToClipboard), findsOneWidget);
  });

  testWidgets('a sent message has the full menu', (tester) async {
    final (chat, _) = await open(tester, 'Done', EventStatus.synced);
    final l10n = L10n.of(chat.context);
    await rightClick(tester, 'Done');
    expect(find.byTooltip(l10n.addReaction), findsOneWidget);
    expect(find.text(l10n.reply), findsOneWidget);
    expect(find.text(l10n.info), findsOneWidget);
  });

  testWidgets('Delete takes a failed message away and sends nothing', (
    tester,
  ) async {
    final (chat, room) = await open(tester, 'Oops', EventStatus.error);
    await rightClick(tester, 'Oops');
    await tester.tap(find.text(L10n.of(chat.context).delete));
    await settle(tester);
    expect(
      chat.timeline!.events.where((event) => event.body == 'Oops'),
      isEmpty,
    );
    expect(room.sentEvents, isEmpty);
    expect(room.sentTexts, isEmpty);
  });
}
