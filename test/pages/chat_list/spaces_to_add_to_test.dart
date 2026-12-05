// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:fluffychat/pages/chat_list/chat_list_selection.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:matrix/matrix.dart';

import 'chat_list_fakes.dart';

void main() {
  late FakeChatListClient client;

  setUp(() async {
    client = await setUpFakeChatList('spaces to add to');
  });

  tearDown(() => tearDownFakeChatList(client));

  /// A space with no children, which the user may add chats to.
  Room ownSpace(String id, String name) {
    final space = addFakeSpace(client, id, name, const []);
    space.setState(
      StrippedStateEvent(
        type: EventTypes.RoomPowerLevels,
        content: {
          'users': {client.userID!: 100},
        },
        senderId: client.userID!,
        stateKey: '',
      ),
    );
    return space;
  }

  test('a selected space is not offered as a space to add it to', () {
    final work = ownSpace('!work:x', 'Work');
    final family = ownSpace('!family:x', 'Family');
    final chat = addFakeChat(client, '!chat:x', 'Harrison Young');

    expect(spacesToAddTo(client, [work]), [family]);
    // With a chat beside it, the space still takes the chat.
    expect(spacesToAddTo(client, [work, chat]), unorderedEquals([work, family]));
  });
}
