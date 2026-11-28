// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:fluffychat/utils/bridge_provisioning.dart';
import 'package:fluffychat/utils/new_chat/new_chat_people.dart';
import 'package:flutter_test/flutter_test.dart';

const _imessage = NetworkRef(key: '!imsg-space:x', name: 'iMessage');
const _gmessages = NetworkRef(key: '!gm-space:x', name: 'Google Messages');

const _gmBridge = BridgeInfo(
  name: 'gmessages',
  networkId: 'gmessages',
  displayName: 'Google Messages',
  icon: null,
  loginId: 'login-gmessages',
  spaceRoomId: '!gm-space:x',
);

/// Harrison as Grayson's account knows him: a merged contact on iMessage
/// with his number, and two more Google Messages chats, each with a ghost
/// the bridge's contact list ties to his number.
void main() {
  const phone = '+14045550123';
  final chats = [
    const ChatPersonInput(
      chat: 'group-drew-harrison',
      name: 'Drew Andersen, Harrison Young',
      group: true,
      networks: [_imessage, _gmessages],
    ),
    const ChatPersonInput(
      chat: 'harrison-merged',
      name: 'Harrison Young',
      phone: phone,
      userIds: ['@imessage_harrison:x'],
      networks: [_imessage],
    ),
    const ChatPersonInput(
      chat: 'harrison-gm-1',
      name: 'Harrison Young',
      userIds: ['@gmessages_h1:x'],
      networks: [_gmessages],
    ),
    const ChatPersonInput(
      chat: 'harrison-gm-2',
      name: 'Harrison Young',
      userIds: ['@gmessages_h2:x'],
      networks: [_gmessages],
    ),
    const ChatPersonInput(
      chat: 'group-nick-harrison',
      name: 'Nick Andrist, Harrison Young',
      group: true,
      networks: [_imessage],
    ),
  ];
  final contacts = [
    for (final ghost in ['h1', 'h2'])
      BridgeContactInput(
        _gmBridge,
        BridgeUser(
          id: ghost,
          name: 'Harrison Young',
          identifiers: const ['tel:$phone'],
          mxid: '@gmessages_$ghost:x',
        ),
      ),
  ];

  test('every chat and ghost of one person is one row', () {
    final people = mergeNewChatPeople(
      query: 'har',
      chats: chats,
      bridgeContacts: contacts,
    );
    final harrisons = people.where((p) => p.name == 'Harrison Young');
    expect(harrisons, hasLength(1));
    final harrison = harrisons.single;
    // The row opens the merged contact, and shows both networks.
    expect(harrison.chat, 'harrison-merged');
    expect(harrison.networks.map((n) => n.name), [
      'iMessage',
      'Google Messages',
    ]);
    expect(
      harrison.userIds,
      containsAll(['@gmessages_h1:x', '@gmessages_h2:x']),
    );
  });

  test('people come before the group chats they are in', () {
    final people = mergeNewChatPeople(
      query: 'harr',
      chats: chats,
      bridgeContacts: contacts,
    );
    expect(people.first.name, 'Harrison Young');
    expect(people.skip(1).every((p) => p.group), isTrue);
  });
}
