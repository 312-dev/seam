// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

// ignore_for_file: implementation_imports, depend_on_referenced_packages

import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pages/chat/events/html_message.dart';
import 'package:fluffychat/pages/chat/events/message.dart';
import 'package:fluffychat/utils/merged_contacts/network_colors.dart';
import 'package:fluffychat/widgets/avatar.dart';
import 'package:fluffychat/widgets/matrix.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:matrix/matrix.dart';
import 'package:matrix/src/models/timeline_chunk.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../pages/chat_list/chat_list_fakes.dart';

const _harrison = '@imessage_harrison:x';

/// A mention in a bubble is the name in bold, in the bubble's text colour,
/// with no chip around it and no avatar; a mention of the user stands out in
/// the accent colour on someone else's bubble. It still opens whom or what
/// it mentions, shows a click cursor and reads as a button to a screen
/// reader.
void main() {
  late FakeChatListClient client;
  late Room lounge;

  setUp(() async {
    client = await setUpFakeChatList('mention names');
    // The room #lounge:x names, which a tap on its mention opens.
    lounge = addFakeChat(client, '!lounge:x', 'Lounge');
    lounge.setState(
      StrippedStateEvent(
        type: EventTypes.RoomCanonicalAlias,
        content: {'alias': '#lounge:x'},
        senderId: '@admin:x',
        stateKey: '',
      ),
    );
  });

  tearDown(() => tearDownFakeChatList(client));

  Room chat(String id, {bool bridged = false}) {
    final room = addFakeChat(client, id, 'Squad Goals');
    if (bridged) addFakeBridge(room);
    for (final (user, name) in [
      (_harrison, 'Harrison Young'),
      (client.userID!, 'Gray'),
    ]) {
      room.setState(
        StrippedStateEvent(
          type: EventTypes.RoomMember,
          content: {'membership': 'join', 'displayname': name},
          senderId: user,
          stateKey: user,
        ),
      );
    }
    return room;
  }

  Event message(Room room, String sender) => Event(
    content: {
      'msgtype': 'm.text',
      'body': 'Harrison, #lounge and Gray',
      'format': 'org.matrix.custom.html',
      'formatted_body':
          '<a href="https://matrix.to/#/$_harrison">Harrison</a>, '
          '<a href="https://matrix.to/#/#lounge:x">#lounge</a> and '
          '<a href="https://matrix.to/#/${client.userID}">Gray</a>',
    },
    type: EventTypes.Message,
    eventId: r'$m',
    senderId: sender,
    originServerTs: DateTime(2026, 12, 1, 10),
    status: EventStatus.synced,
    room: room,
  );

  /// Shows [event] in its bubble, under a router with a page for a chat.
  Future<void> pump(WidgetTester tester, Event event) async {
    final prefs = await SharedPreferences.getInstance();
    final router = GoRouter(
      routes: [
        GoRoute(
          path: '/',
          builder: (_, _) => Scaffold(
            body: ListView(
              children: [
                Message(
                  event,
                  bigEmojis: const {},
                  onSelect: (_) {},
                  onInfoTab: (_) {},
                  scrollToEventId: (_) {},
                  onSwipe: () {},
                  onMention: () {},
                  onEdit: () {},
                  enterThread: null,
                  singleSelected: false,
                  hideReactionPicker: true,
                  networkColor: NetworkColors.bubbleColorOf(event.room),
                  timeline: Timeline(
                    room: event.room,
                    chunk: TimelineChunk(events: [event]),
                  ),
                ),
              ],
            ),
          ),
        ),
        GoRoute(
          path: '/rooms/:roomid',
          builder: (_, state) => Text('chat ${state.pathParameters['roomid']}'),
        ),
      ],
    );
    await tester.pumpWidget(
      Provider<MatrixState>.value(
        value: FakeMatrix(client, prefs),
        child: MaterialApp.router(
          localizationsDelegates: L10n.localizationsDelegates,
          supportedLocales: L10n.supportedLocales,
          routerConfig: router,
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  Finder user(String id) => find.byKey(Key('user_pill_$id'));
  final room = find.byKey(const Key('room_pill_#lounge:x'));
  Finder label(Finder mention) => find.descendant(
    of: mention,
    matching: find.byKey(const ValueKey('mention_label')),
  );
  TextStyle style(WidgetTester tester, Finder mention) =>
      tester.widget<Text>(label(mention)).style!;
  HtmlMessage html(WidgetTester tester) =>
      tester.widget<HtmlMessage>(find.byType(HtmlMessage));

  testWidgets('a mention has no chip and no avatar', (tester) async {
    await pump(tester, message(chat('!in:x'), _harrison));
    for (final mention in [user(_harrison), room, user(client.userID!)]) {
      expect(mention, findsOneWidget);
      expect(
        find.descendant(
          of: mention,
          matching: find.byKey(const ValueKey('mention_chip')),
        ),
        findsNothing,
      );
      expect(
        find.descendant(of: mention, matching: find.byType(Avatar)),
        findsNothing,
      );
    }
  });

  testWidgets('a mention is the name in bold, in the bubble\'s text and its '
      'size, with no "@", a room\'s with its "#"', (tester) async {
    await pump(tester, message(chat('!out:x', bridged: true), client.userID!));
    final bubble = html(tester);
    for (final mention in [user(_harrison), room]) {
      final s = style(tester, mention);
      expect(s.fontWeight, FontWeight.bold);
      expect(s.color, bubble.textColor);
      expect(s.fontSize, bubble.fontSize);
    }
    expect(tester.widget<Text>(label(user(_harrison))).data, 'Harrison');
    expect(tester.widget<Text>(label(room)).data, '#lounge');
  });

  testWidgets('a mention of the user is in the accent colour on someone '
      'else\'s bubble', (tester) async {
    await pump(tester, message(chat('!in:x'), _harrison));
    final scheme = Theme.of(
      tester.element(find.byType(HtmlMessage)),
    ).colorScheme;
    final s = style(tester, user(client.userID!));
    expect(s.color, scheme.primary);
    expect(s.fontWeight, FontWeight.bold);
  });

  testWidgets('and in the bubble\'s text colour on the user\'s own', (
    tester,
  ) async {
    await pump(tester, message(chat('!out:x', bridged: true), client.userID!));
    expect(style(tester, user(client.userID!)).color, html(tester).textColor);
  });

  testWidgets('a tap opens what it mentions', (tester) async {
    await pump(tester, message(chat('!in:x'), _harrison));
    await tester.tap(label(room));
    await tester.pumpAndSettle();
    expect(find.text('chat ${lounge.id}'), findsOneWidget);
  });

  testWidgets('it shows a click cursor and reads as a button with the full '
      'name', (tester) async {
    final semantics = tester.ensureSemantics();
    await pump(tester, message(chat('!in:x'), _harrison));
    expect(
      tester
          .widget<MouseRegion>(
            find
                .descendant(
                  of: user(_harrison),
                  matching: find.byType(MouseRegion),
                )
                .first,
          )
          .cursor,
      SystemMouseCursors.click,
    );
    expect(
      tester.getSemantics(user(_harrison)),
      isSemantics(isButton: true, label: 'Harrison Young'),
    );
    expect(
      tester.getSemantics(room),
      isSemantics(isButton: true, label: 'Lounge'),
    );
    semantics.dispose();
  });
}
