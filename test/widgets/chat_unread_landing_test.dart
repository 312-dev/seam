// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

// ignore_for_file: depend_on_referenced_packages

import 'package:fluffychat/config/setting_keys.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pages/chat/chat.dart';
import 'package:fluffychat/pages/chat/chat_event_list.dart';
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

/// Where a chat with unread messages lands when it opens: the "Read up to
/// here" divider just under the top of the timeline with the unread
/// messages below it, held there while what is around it changes size,
/// and at the bottom when nothing from anyone else is unread.
void main() {
  late FakeChatListClient client;
  late FakeChatListRoom room;
  const partner = '@imessage_drew:x';
  const me = '@me:x';
  final start = DateTime(2026, 11, 27, 9);
  var serial = 0;

  setUp(() async {
    client = await setUpFakeChatList('unread landing');
    await AppSettings.sendTypingNotifications.setItem(false);
    room = addFakeChat(client, '!drew:x', 'Drew Andersen', partner: partner);
    for (final user in [partner, me]) {
      room.setState(
        StrippedStateEvent(
          type: EventTypes.RoomMember,
          content: {'membership': 'join'},
          senderId: user,
          stateKey: user,
        ),
      );
    }
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMessageHandler(
          'dev.flutter.pigeon.wakelock_plus_platform_interface.WakelockPlusApi.toggle',
          (_) async =>
              const StandardMessageCodec().encodeMessage(<Object?>[null]),
        );
  });

  tearDown(() => tearDownFakeChatList(client));

  Event message(String sender, String body, {String? type}) {
    final i = serial++;
    return Event(
      content: {'msgtype': 'm.text', 'body': body},
      type: type ?? EventTypes.Message,
      eventId: '\$e$i',
      senderId: sender,
      originServerTs: start.add(Duration(minutes: i)),
      room: room,
    );
  }

  String text(int i, {int lines = 2, String kind = 'Message'}) =>
      List.filled(lines, '$kind number $i of the chat').join('\n');

  /// Puts [events] (oldest first) in the room with the read marker on
  /// [fullyRead], as a sync leaves a chat with messages not yet read.
  void history(List<Event> events, Event fullyRead) {
    room.timelineEvents = events;
    room.lastEvent = events.last;
    room.roomAccountData['m.fully_read'] = BasicEvent(
      type: 'm.fully_read',
      content: {'event_id': fullyRead.eventId},
    );
  }

  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 6; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)),
      );
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  Future<ChatController> open(WidgetTester tester) async {
    tester.view.physicalSize = const Size(1200, 2400);
    tester.view.devicePixelRatio = 3;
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
    // A correction made after the last frame shows in the next one.
    await tester.pump();
    return tester.state<ChatController>(find.byType(ChatPageWithRoom));
  }

  final divider = find.text('Read up to here');

  Rect timelineRect(WidgetTester tester) => tester.getRect(
    find
        .descendant(
          of: find.byType(ChatEventList),
          matching: find.byType(Scrollable),
        )
        .first,
  );

  /// Replaces the event [old] in the open timeline with one whose text is
  /// [lines] lines long, as a link preview or picture loading in makes a
  /// message taller.
  Future<void> grow(
    WidgetTester tester,
    ChatController chat,
    Event old, {
    int lines = 12,
  }) async {
    final events = chat.timeline!.events;
    final index = events.indexWhere((e) => e.eventId == old.eventId);
    events[index] = Event(
      content: {
        'msgtype': 'm.text',
        'body': text(0, lines: lines),
      },
      type: old.type,
      eventId: old.eventId,
      senderId: old.senderId,
      originServerTs: old.originServerTs,
      room: room,
    );
    chat.updateView();
    await settle(tester);
  }

  /// Forty messages read, then twelve unread from Drew.
  (List<Event>, Event) readThenUnread() {
    final read = [
      for (var i = 0; i < 40; i++) message(i.isEven ? partner : me, text(i)),
    ];
    final unread = [
      for (var i = 0; i < 12; i++) message(partner, text(i, kind: 'Unread')),
    ];
    return ([...read, ...unread], read.last);
  }

  testWidgets('the divider lands just under the top of the timeline', (
    tester,
  ) async {
    final (events, marker) = readThenUnread();
    history(events, marker);
    await open(tester);
    expect(divider, findsOneWidget, reason: 'the divider is on screen');
    final list = timelineRect(tester);
    final top = tester.getRect(divider).top;
    expect(top, greaterThanOrEqualTo(list.top));
    // Within the first fifth, not centred.
    expect(top - list.top, lessThan(list.height / 5));
  });

  testWidgets('the divider holds while an unread message below it grows', (
    tester,
  ) async {
    final (events, marker) = readThenUnread();
    history(events, marker);
    final chat = await open(tester);
    final before = tester.getRect(divider).top;
    await grow(tester, chat, events[events.indexOf(marker) + 1]);
    expect(tester.getRect(divider).top, moreOrLessEquals(before, epsilon: 1));
  });

  testWidgets('the divider holds while a read message above it grows', (
    tester,
  ) async {
    final (events, marker) = readThenUnread();
    history(events, marker);
    final chat = await open(tester);
    final before = tester.getRect(divider).top;
    await grow(tester, chat, marker);
    expect(tester.getRect(divider).top, moreOrLessEquals(before, epsilon: 1));
  });

  testWidgets('once the user scrolls, the timeline is theirs', (tester) async {
    final (events, marker) = readThenUnread();
    history(events, marker);
    final chat = await open(tester);
    await tester.drag(divider, const Offset(0, 120));
    await settle(tester);
    final before = tester.getRect(divider).top;
    // The message below the divider grows by eleven lines and pushes it up.
    await grow(tester, chat, events[events.indexOf(marker) + 1]);
    expect(tester.getRect(divider).top, lessThan(before - 50));
  });

  testWidgets('a short unread run opens at the bottom with the divider in '
      'view', (tester) async {
    final read = [
      for (var i = 0; i < 40; i++) message(i.isEven ? partner : me, text(i)),
    ];
    final unread = [for (var i = 0; i < 2; i++) message(partner, text(i))];
    history([...read, ...unread], read.last);
    final chat = await open(tester);
    expect(chat.scrollController.position.pixels, 0);
    final list = timelineRect(tester);
    final top = tester.getRect(divider).top;
    expect(top, greaterThan(list.top));
    expect(top, lessThan(list.bottom));
  });

  testWidgets('after a short unread run, the divider holds where the bottom '
      'left it while a message below it grows', (tester) async {
    final read = [
      for (var i = 0; i < 40; i++) message(i.isEven ? partner : me, text(i)),
    ];
    final unread = [for (var i = 0; i < 2; i++) message(partner, text(i))];
    history([...read, ...unread], read.last);
    final chat = await open(tester);
    final before = tester.getRect(divider).top;
    await grow(tester, chat, unread.first, lines: 30);
    await tester.pump();
    expect(tester.getRect(divider).top, moreOrLessEquals(before, epsilon: 1));
  });

  testWidgets('with only the user\'s own messages after the marker, it '
      'opens at the bottom', (tester) async {
    client.roomPreviewLastEvents.add(EventTypes.Reaction);
    final read = [
      for (var i = 0; i < 40; i++) message(i.isEven ? partner : me, text(i)),
    ];
    final mine = [for (var i = 0; i < 6; i++) message(me, text(i))];
    // Drew reacting to the last of them is what leaves the chat unread.
    final reaction = Event(
      content: {
        'm.relates_to': {
          'rel_type': RelationshipTypes.reaction,
          'event_id': mine.last.eventId,
          'key': '👍',
        },
      },
      type: EventTypes.Reaction,
      eventId: '\$reaction',
      senderId: partner,
      originServerTs: start.add(const Duration(hours: 2)),
      room: room,
    );
    history([...read, ...mine, reaction], mine.first);
    expect(room.hasNewMessages, isTrue);
    final chat = await open(tester);
    expect(chat.scrollController.position.pixels, 0);
    expect(divider, findsNothing);
  });
}
