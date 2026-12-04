// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:fluffychat/utils/merged_contacts/contact_identifiers.dart';
import 'package:fluffychat/utils/merged_contacts/group_people.dart';
import 'package:fluffychat/utils/merged_contacts/join_rules.dart';
import 'package:fluffychat/utils/merged_contacts/networks.dart';
import 'package:fluffychat/utils/merged_contacts/store.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:matrix/matrix.dart';

import '../../pages/chat_list/chat_list_fakes.dart';

const _drewIm = '@imessage_tel=3a+14045550142:x';
const _nickIm = '@imessage_tel=3a+14045550101:x';
const _drewXb = '@xbox_2535400000000001:x';
const _yelowXb = '@xbox_2535400000000002:x';
const _runnerXb = '@xbox_2535400000000003:x';
const _xboxPeople = {
  _drewXb: 'Drewster2461',
  _yelowXb: 'yelowjackets',
  _runnerXb: 'runnerkid777',
};

void main() {
  late FakeChatListClient client;
  late MergedContactsStore store;

  setUp(() async {
    client = await setUpFakeChatList('group people');
    store = MergedContactsStore.forClient(client);
  });
  tearDown(() => tearDownFakeChatList(client));

  void file(String id, String network) {
    final space = client.rooms
        .where((r) => r.isSpace && r.name == network)
        .firstOrNull;
    if (space == null) {
      addFakeSpace(client, '!sp-$network:x', network, [id]);
      return;
    }
    space.setState(
      StrippedStateEvent(
        type: EventTypes.SpaceChild,
        content: {
          'via': ['x'],
        },
        senderId: '@bridge:x',
        stateKey: id,
      ),
    );
  }

  Room groupChat(
    String id,
    String network,
    Map<String, String> people, {
    String? name,
    bool groupDm = false,
  }) {
    final room = addFakeBridgedGroup(
      client,
      id,
      people: people,
      name: name,
      bot: '@${network.toLowerCase()}bot:x',
      network: network,
      groupDm: groupDm,
    );
    file(id, network);
    return room;
  }

  Room dm(String id, String name, String network, String partner) {
    final room = addFakeChat(client, id, name, partner: partner);
    file(id, network);
    return room;
  }

  Room squad() => groupChat('!squad:x', 'iMessage', {
    _drewIm: 'Drew Andersen',
    _nickIm: 'Nick Andrist',
  }, name: 'Squad Goals');

  Room xbox([String id = '!xg:x']) =>
      groupChat(id, 'Xbox', _xboxPeople, groupDm: true);

  /// Drew's chats on iMessage and Xbox, merged: Drewster2461 is him.
  Future<void> linkDrew() async {
    dm('!drewim:x', 'Drew Andersen', 'iMessage', _drewIm);
    dm('!drewxb:x', 'Drewster2461', 'Xbox', _drewXb);
    await store.merge(['!drewim:x', '!drewxb:x']);
  }

  GroupPeople? compare(Room a, Room b) => PeopleIndex(
    client,
    spaces: spacesByChild(client),
    identifiersOf: (id) =>
        identifiersFromUserId(id, defaultRegion: 'US').toSet(),
    contacts: store.contacts,
  ).compare([a], [b]);

  group('who is the same person', () {
    test('no one, before Drew is linked', () {
      final p = compare(squad(), xbox())!;
      expect(p.both, isEmpty);
      expect(p.onlyCurrent, ['Drew Andersen', 'Nick Andrist']);
      expect(p.onlyIncoming, ['Drewster2461', 'runnerkid777', 'yelowjackets']);
      expect(p.knownThere, 0);
      expect(p.suggests, isFalse);
    });

    test('the people of a merged one-to-one contact', () async {
      await linkDrew();
      final p = compare(squad(), xbox())!;
      expect(p.both, ['Drew Andersen']);
      expect(p.onlyCurrent, ['Nick Andrist']);
      expect(p.onlyIncoming, ['runnerkid777', 'yelowjackets']);
      expect(p.knownThere, 1);
    });

    test('users who share a phone number', () {
      final sms = groupChat('!sms:x', 'Google Messages', {
        '@gmessages_tel=3a+14045550142:x': 'Drew A',
        '@gmessages_7:x': 'Mia',
      });
      final p = compare(squad(), sms)!;
      expect(p.both, ['Drew Andersen']);
      expect(p.onlyIncoming, ['Mia']);
    });

    test('the same user ID', () {
      final a = groupChat('!a:x', 'Alpha', {'@sam:x': 'Sam', '@kim:x': 'Kim'});
      final b = groupChat('!b:x', 'Beta', {'@sam:x': 'Samuel'});
      expect(compare(a, b)!.both, ['Sam']);
    });

    test('one name only one person on each side has', () {
      final a = groupChat('!a:x', 'Alpha', {
        '@alpha_1:x': 'Sam Lee',
        '@alpha_2:x': 'Kim',
        '@alpha_3:x': 'Kim',
      });
      final b = groupChat('!b:x', 'Beta', {
        '@beta_1:x': 'sam  lee',
        '@beta_2:x': 'Kim',
      });
      final p = compare(a, b)!;
      expect(p.both, ['Sam Lee']);
      expect(p.onlyCurrent, ['Kim', 'Kim']);
      expect(p.onlyIncoming, ['Kim']);
    });

    test('nothing while a member list is not all in memory', () {
      final x = xbox();
      x.summary = RoomSummary.fromJson({
        'm.joined_member_count': 40,
        'm.invited_member_count': 0,
      });
      expect(compare(squad(), x), isNull);
    });
  });

  group('when shared people suggest a group', () {
    test('one, when no one else is known on that network', () async {
      await linkDrew();
      expect(compare(squad(), xbox())!.suggests, isTrue);
    });

    test('not one, when someone else known there is missing', () async {
      await linkDrew();
      // Nick's Xbox chat: he is known on Xbox, and not in this group.
      dm('!nickxb:x', 'nickA', 'Xbox', '@xbox_9:x');
      dm('!nickim:x', 'Nick Andrist', 'iMessage', _nickIm);
      await store.merge(['!nickim:x', '!nickxb:x']);
      final p = compare(squad(), xbox())!;
      expect(p.both, ['Drew Andersen']);
      expect(p.knownThere, 2);
      expect(p.suggests, isFalse);
    });

    test('two, whoever else is known there', () async {
      await linkDrew();
      dm('!nickxb:x', 'nickA', 'Xbox', '@xbox_9:x');
      dm('!nickim:x', 'Nick Andrist', 'iMessage', _nickIm);
      await store.merge(['!nickim:x', '!nickxb:x']);
      final x = groupChat('!xg:x', 'Xbox', {
        ..._xboxPeople,
        '@xbox_9:x': 'nickA',
      }, groupDm: true);
      final p = compare(squad(), x)!;
      expect(p.both, ['Drew Andersen', 'Nick Andrist']);
      expect(p.suggests, isTrue);
    });
  });

  group('the suggestions of a group', () {
    test('come by name first, then by people shared, most first', () async {
      await linkDrew();
      final current = squad();
      groupChat('!named:x', 'Telegram', {
        '@tg_1:x': 'Ola',
      }, name: 'squad goals');
      // Drew alone on Xbox; Drew and Nick (same number) on Google Messages.
      xbox();
      groupChat('!gm:x', 'Google Messages', {
        '@gmessages_tel=3a+14045550142:x': 'Drew',
        '@gmessages_tel=3a+14045550101:x': 'Nick',
      });
      // Strangers on Signal.
      groupChat('!sig:x', 'Signal', {
        '@signal_1:x': 'Pat',
        '@signal_2:x': 'Lu',
      });
      final suggested = ChatJoinRules.of(current).suggestions();
      expect(
        [
          for (final s in suggested)
            (s.plan.incoming.first.id, s.byPeople, s.plan.people?.both.length),
        ],
        [('!named:x', false, 0), ('!gm:x', true, 2), ('!xg:x', true, 1)],
      );
    });

    test('leave out a group on a network the conversation has', () async {
      await linkDrew();
      final current = squad();
      xbox();
      final other = groupChat('!other:x', 'Xbox', {'@xbox_8:x': 'Ola'});
      await store.merge([current.id, other.id]);
      expect(ChatJoinRules.of(current).suggestions(), isEmpty);
    });

    test('of a one-to-one chat are never by people', () async {
      await linkDrew();
      xbox();
      final suggested = ChatJoinRules.of(
        client.getRoomById('!drewim:x')!,
      ).suggestions();
      expect(suggested.where((s) => s.byPeople), isEmpty);
    });
  });

  test('first names where they tell people apart', () {
    expect(
      shortPeopleNames(['Drew Andersen', 'Nick Andrist', 'runnerkid777']),
      {
        'Drew Andersen': 'Drew',
        'Nick Andrist': 'Nick',
        'runnerkid777': 'runnerkid777',
      },
    );
    expect(shortPeopleNames(['Drew Andersen', 'Drew Smith', '+1 404 555']), {
      'Drew Andersen': 'Drew Andersen',
      'Drew Smith': 'Drew Smith',
      '+1 404 555': '+1 404 555',
    });
  });
}
