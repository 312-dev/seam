// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';

import 'package:fluffychat/pages/chat_list/chat_list_item.dart';
import 'package:fluffychat/utils/room_kind.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:matrix/matrix.dart';

import 'chat_list_fakes.dart';

/// A chat named after a person whose member event is not loaded shows
/// their user ID's localpart, formatted, and their display name once the
/// member event arrives, without anything else redrawing the list.
void main() {
  late FakeChatListClient client;
  late FakeChatListRoom room;
  late Completer<Map<String, Object?>> server;
  const bob = '@bob:localhost';

  setUp(() async {
    client = await setUpFakeChatList('room label update');
    room = addFakeUnloadedDirectChat(client, '!bob:localhost', bob);
    // The server's answer to the request for the member alone.
    server = Completer();
    client.serverMemberStates[(room.id, bob)] = server.future;
  });

  tearDown(() => tearDownFakeChatList(client));

  /// Lets the database and the server's answer, which come outside the fake
  /// clock, catch up.
  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 8; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)),
      );
      await tester.pump(const Duration(milliseconds: 300));
    }
  }

  Finder label(String text) => find.descendant(
    of: find.byType(ChatListItem),
    matching: find.text(text, findRichText: true),
  );

  testWidgets('the chat list names the chat after the person once the '
      'server answers for their member event', (tester) async {
    await pumpFakeChatList(tester, client);
    await settle(tester);
    expect(room.getState(EventTypes.RoomMember, bob), isNull);
    expect(label('Bob'), findsOneWidget);

    server.complete({'membership': 'join', 'displayname': 'bob'});
    await settle(tester);
    expect(room.chatDisplayname(), 'bob');
    expect(label('bob'), findsOneWidget);
    expect(label('Bob'), findsNothing);
  });
}
