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
/// with his number, and two more Google Messages chats he never linked to
/// it, each with a ghost the bridge's contact list gives his number.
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

  test('chats that share a number but are not linked stay apart', () {
    final people = mergeNewChatPeople(
      query: 'har',
      chats: chats,
      bridgeContacts: contacts,
    );
    final harrisons = people.where((p) => p.name == 'Harrison Young');
    // The merged contact, and each Google Messages chat on its own, each
    // with its own one network.
    expect(harrisons.map((p) => p.chat), [
      'harrison-merged',
      'harrison-gm-1',
      'harrison-gm-2',
    ]);
    expect(harrisons.map((p) => p.networks.map((n) => n.name).toList()), [
      ['iMessage'],
      ['Google Messages'],
      ['Google Messages'],
    ]);
  });

  test('a contact joins only the chat with its own ghost', () {
    final people = mergeNewChatPeople(
      query: 'har',
      chats: chats,
      bridgeContacts: contacts,
    );
    final gm1 = people.singleWhere((p) => p.chat == 'harrison-gm-1');
    // The bridge's entry for that ghost gives the chat its number.
    expect(gm1.phones, [phone]);
    expect(gm1.bridgeUsers.keys, ['gmessages']);
    // The merged contact shares the number, but is not linked to them.
    final merged = people.singleWhere((p) => p.chat == 'harrison-merged');
    expect(merged.userIds, ['@imessage_harrison:x']);
    expect(merged.bridgeUsers, isEmpty);
  });

  test('an address book entry joins the one chat with its number', () {
    final people = mergeNewChatPeople(
      query: 'har',
      chats: chats,
      phoneBook: const [
        PhoneBookEntry(name: 'Harrison Young', phones: ['(404) 555-0123']),
      ],
    );
    // Without the bridges' lists only the merged contact has the number.
    expect(people.where((p) => p.name == 'Harrison Young'), hasLength(3));
    final merged = people.singleWhere((p) => p.chat == 'harrison-merged');
    expect(merged.inPhoneBook, isTrue);
    expect(merged.onlyInPhoneBook, isFalse);
  });

  test('an address book entry with a number several chats have stays its '
      'own row', () {
    final people = mergeNewChatPeople(
      query: 'har',
      chats: chats,
      bridgeContacts: contacts,
      phoneBook: const [
        PhoneBookEntry(name: 'Harrison Young', phones: [phone]),
      ],
    );
    // The merged contact and both Google Messages chats have the number,
    // unlinked: the entry picks none of them.
    expect(people.where((p) => p.name == 'Harrison Young'), hasLength(4));
    expect(people.where((p) => p.inPhoneBook).single.chat, isNull);
  });

  test('a contact joins the chat on its own network with its number, under '
      'another ID', () {
    // Sal as Grayson's Google Messages knows him: the chat's ghost is
    // participant 2496, the contact list's 1710, with the number as
    // Google Messages stores it.
    final people = mergeNewChatPeople(
      query: 'sal',
      chats: const [
        ChatPersonInput(
          chat: 'sal-gm',
          name: 'Sal',
          phone: '+12245586820',
          userIds: ['@gmessages_4.2496:x'],
          networks: [_gmessages],
        ),
      ],
      bridgeContacts: [
        BridgeContactInput(
          _gmBridge,
          const BridgeUser(
            id: '4.1710',
            name: 'Sal',
            identifiers: ['tel:2245586820'],
            mxid: '@gmessages_4.1710:x',
          ),
        ),
      ],
      phoneBook: const [
        PhoneBookEntry(name: 'Sal', phones: ['(224) 558-6820']),
      ],
    );
    final sal = people.single;
    expect(sal.chat, 'sal-gm');
    expect(sal.phones, ['+12245586820']);
    expect(sal.bridgeUsers.keys, ['gmessages']);
    expect(sal.inPhoneBook, isTrue);
    expect(sal.networks.map((n) => n.key), ['!gm-space:x']);
  });

  test('a contact with a chat\'s number on another network stays its own '
      'row', () {
    final people = mergeNewChatPeople(
      query: 'sal',
      chats: const [
        ChatPersonInput(
          chat: 'sal-imessage',
          name: 'Sal',
          phone: '+12245586820',
          userIds: ['@imessage_tel=3a+12245586820:x'],
          networks: [_imessage],
        ),
      ],
      bridgeContacts: [
        BridgeContactInput(
          _gmBridge,
          const BridgeUser(
            id: '4.1710',
            name: 'Sal',
            identifiers: ['tel:2245586820'],
            mxid: '@gmessages_4.1710:x',
          ),
        ),
      ],
    );
    expect(people.map((p) => p.chat), ['sal-imessage', null]);
  });

  test('a linked contact is one row with every network', () {
    final people = mergeNewChatPeople(
      query: 'har',
      chats: const [
        ChatPersonInput(
          chat: 'linked',
          name: 'Harrison Young',
          userIds: ['@imessage_harrison:x', '@gmessages_h1:x'],
          networks: [_imessage, _gmessages],
        ),
      ],
    );
    expect(people.single.networks.map((n) => n.name), [
      'iMessage',
      'Google Messages',
    ]);
  });

  test('a row without a chat picture takes a bridge\'s, in the network '
      'order, not the first bridge to answer', () {
    const imBridge = BridgeInfo(
      name: 'imessage',
      networkId: 'imessage',
      displayName: 'iMessage',
      icon: null,
      loginId: 'login-imessage',
      spaceRoomId: '!imsg-space:x',
    );
    final people = mergeNewChatPeople(
      query: 'quinn',
      chats: const [
        ChatPersonInput(
          chat: 'quinn-linked',
          name: 'Quinn',
          userIds: ['@imessage_q:x', '@gmessages_q:x'],
          networks: [_imessage, _gmessages],
        ),
      ],
      bridgeContacts: [
        // Google Messages answers first.
        BridgeContactInput(
          _gmBridge,
          BridgeUser(
            id: 'q',
            name: 'Quinn',
            mxid: '@gmessages_q:x',
            avatarUrl: Uri.parse('mxc://x/gmessages-quinn'),
          ),
        ),
        BridgeContactInput(
          imBridge,
          BridgeUser(
            id: 'q',
            name: 'Quinn',
            mxid: '@imessage_q:x',
            avatarUrl: Uri.parse('mxc://x/imessage-quinn'),
          ),
        ),
      ],
    );
    expect(people.single.avatar, Uri.parse('mxc://x/imessage-quinn'));
  });

  test('people come before the group chats they are in', () {
    final people = mergeNewChatPeople(
      query: 'harr',
      chats: chats,
      bridgeContacts: contacts,
    );
    final groups = people.indexWhere((p) => p.group);
    expect(people.take(groups).every((p) => !p.group), isTrue);
    expect(people.skip(groups).every((p) => p.group), isTrue);
    expect(people.first.name, 'Harrison Young');
  });
}
