// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:fluffychat/utils/merged_contacts/join_rules.dart';
import 'package:fluffychat/utils/merged_contacts/merged_contact.dart';
import 'package:fluffychat/utils/merged_contacts/send_router.dart';
import 'package:fluffychat/utils/merged_contacts/store.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:matrix/matrix.dart';

import '../../pages/chat_list/chat_list_fakes.dart';

void main() {
  late FakeChatListClient client;
  late MergedContactsStore store;

  setUp(() async {
    client = await setUpFakeChatList('join rules');
    store = MergedContactsStore.forClient(client);
  });
  tearDown(() => tearDownFakeChatList(client));

  var spaces = 0;

  /// Puts the room [id] in the space of [network], made when there is none.
  void file(String id, String network) {
    final space = client.rooms
        .where((r) => r.isSpace && r.name == network)
        .firstOrNull;
    if (space == null) {
      addFakeSpace(client, '!space${spaces++}:x', network, [id]);
    } else {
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
  }

  Room chat(
    String id,
    String name,
    String network, {
    String? partner,
    Membership membership = Membership.join,
  }) {
    final room = addFakeChat(
      client,
      id,
      name,
      partner: partner,
      membership: membership,
    );
    file(id, network);
    return room;
  }

  var ghosts = 0;
  Room person(String name, String network, {String? tel, String? mail}) {
    ghosts++;
    final prefix = network.toLowerCase();
    return chat(
      '!$prefix$ghosts:x',
      name,
      network,
      partner: tel != null
          ? '@${prefix}_tel=3a$tel:x'
          : mail != null
          ? '@${prefix}_mailto=3a${mail.replaceAll('@', '=40')}:x'
          : '@${prefix}_$ghosts:x',
    );
  }

  JoinPlan? plan(Room room, Room other) =>
      ChatJoinRules.of(room).planFor(other);

  group('how likely two one-to-one chats are the same person', () {
    const one = '+14045550101', two = '+14045550102';
    const same = NameMatch.same, diff = NameMatch.different;
    const none = NameMatch.missing;
    for (final (label, a, aTel, aMail, b, bTel, bMail, names, ids) in [
      (
        'same number, different names',
        'Nick',
        one,
        null,
        'Wolf',
        one,
        null,
        diff,
        IdentifierMatch.common,
      ),
      (
        'same email, different names',
        'Nick',
        null,
        'n@x.org',
        'Wolf',
        null,
        'N@x.org',
        diff,
        IdentifierMatch.common,
      ),
      (
        'different numbers, same name',
        'Nick Andrist',
        one,
        null,
        'nick  andrist!',
        two,
        null,
        same,
        IdentifierMatch.different,
      ),
      (
        'strangers with numbers',
        'Nick',
        one,
        null,
        'Wolf',
        two,
        null,
        diff,
        IdentifierMatch.different,
      ),
      (
        'a number on one side and an email on the other',
        'Nick',
        one,
        null,
        'Wolf',
        null,
        'w@x.org',
        diff,
        IdentifierMatch.different,
      ),
      (
        'nothing to compare on one side',
        'Nick',
        one,
        null,
        'Wolf',
        null,
        null,
        diff,
        IdentifierMatch.missing,
      ),
      (
        'the same short code on both',
        '83356',
        null,
        null,
        '83356',
        null,
        null,
        none,
        IdentifierMatch.missing,
      ),
      (
        'nothing but punctuation and pictures',
        '\u{1F525}!',
        null,
        null,
        '\u{1F525}!',
        null,
        null,
        none,
        IdentifierMatch.missing,
      ),
      (
        'the same email address as the title',
        'a@x.org',
        null,
        null,
        'a@x.org',
        null,
        null,
        none,
        IdentifierMatch.missing,
      ),
      (
        'unnamed chats',
        'Empty chat',
        null,
        null,
        'Empty chat',
        null,
        null,
        none,
        IdentifierMatch.missing,
      ),
      (
        'a number written with a word',
        'tel:+33123456789',
        null,
        null,
        'tel: +33 1 23 45 67 89',
        null,
        null,
        none,
        IdentifierMatch.common,
      ),
      (
        'the same name with no number anywhere',
        'Nick',
        null,
        null,
        'Nick',
        null,
        null,
        same,
        IdentifierMatch.missing,
      ),
    ]) {
      test(label, () {
        final p = plan(
          person(a, 'Alpha', tel: aTel, mail: aMail),
          person(b, 'Beta', tel: bTel, mail: bMail),
        )!;
        expect((p.names, p.identifiers), (names, ids));
        expect(
          p.needsConfirmation,
          names != NameMatch.same && ids != IdentifierMatch.common,
        );
      });
    }

    test('every room of the contact is compared', () async {
      final nick = person('Nick', 'Alpha');
      final second = person('Nicholas', 'Beta', tel: one);
      await store.merge([nick.id, second.id]);
      expect(
        plan(nick, person('Wolf', 'Gamma', tel: one))!.needsConfirmation,
        isFalse,
      );
      expect(
        plan(nick, person('nicholas', 'Gamma'))!.needsConfirmation,
        isFalse,
      );
      final stranger = plan(nick, person('Wolf', 'Gamma', tel: two))!;
      expect(stranger.needsConfirmation, isTrue);
      expect(stranger.identifiers, IdentifierMatch.different);
    });

    test('a name the user gave the contact is compared too', () async {
      final nick = person('Nick', 'Alpha');
      final id = await store.merge([nick.id, person('Nick', 'Beta').id]);
      await store.rename(id, 'Wolf');
      expect(plan(nick, person('Wolf', 'Gamma'))!.needsConfirmation, isFalse);
    });
  });

  test('groups go by their names alone', () {
    final a = chat('!ga:x', 'Weekend crew', 'Alpha');
    final b = chat('!gb:x', 'weekend crew', 'Beta');
    final c = chat('!gc:x', 'Work crew', 'Beta');
    final d = chat('!gd:x', '2024', 'Alpha');
    final e = chat('!ge:x', '2024', 'Beta');
    expect(plan(a, b)!.needsConfirmation, isFalse);
    expect(plan(a, c)!.names, NameMatch.different);
    expect(plan(a, c)!.needsConfirmation, isTrue);
    expect(plan(d, e)!.names, NameMatch.missing);
    expect(plan(d, e)!.needsConfirmation, isTrue);
  });

  test('what can be picked', () {
    final nick = person('Nick', 'Alpha');
    final group = chat('!g:x', 'Crew', 'Alpha');
    final wolf = person('Wolf', 'Beta');
    addFakeBridge(wolf, bot: '@betabot:x', network: 'Beta');
    final crew = chat('!g2:x', 'Other crew', 'Beta');
    expect(plan(nick, nick), isNull);
    expect(plan(nick, wolf), isNotNull);
    expect(plan(nick, crew), isNull, reason: 'a group');
    expect(plan(group, crew), isNotNull);
    expect(plan(group, wolf), isNull, reason: 'a one-to-one chat');
    expect(
      plan(
        nick,
        chat('!inv:x', 'I', 'Beta', partner: '@beta_7:x', membership: .invite),
      ),
      isNull,
      reason: 'an invite',
    );
    expect(
      plan(nick, addFakeChat(client, '!m:x', 'M', partner: '@m:x')),
      isNull,
      reason: 'not bridged',
    );
    expect(
      plan(nick, chat('!self:x', 'Me', 'Beta', partner: '@me:x')),
      isNull,
      reason: 'the user',
    );
    expect(
      plan(nick, chat('!bot:x', 'B', 'Beta', partner: '@betabot:x')),
      isNull,
      reason: 'a bridge bot',
    );
    expect(
      plan(nick, chat('!bot2:x', 'B', 'Beta', partner: '@newbot:x')),
      isNull,
      reason: 'the bot of a bridge without chats',
    );
    final mgmt = chat('!mgmt:x', 'Management', 'Beta')
      ..summary = RoomSummary.fromJson({
        'm.joined_member_count': 2,
        'm.heroes': [],
      });
    addFakeBridge(mgmt, bot: '@betabot:x', network: 'Beta');
    expect(plan(group, mgmt), isNull, reason: 'nobody but the bot');
    for (final space in client.rooms.where((r) => r.isSpace).toList()) {
      expect(plan(nick, space), isNull);
      expect(plan(group, space), isNull);
    }
  });

  group('a group DM of a bridge', () {
    const xboxPeople = {
      '@xbox_2535400000000001:x': 'Drewster2461',
      '@xbox_2535400000000002:x': 'yelowjackets',
      '@xbox_2535400000000003:x': 'runnerkid777',
    };

    Room xboxGroup(
      String id, {
      bool listed = false,
      Map<String, String> people = xboxPeople,
    }) {
      final room = addFakeBridgedGroup(
        client,
        id,
        people: people,
        listed: listed,
      );
      file(id, 'Xbox');
      return room;
    }

    /// A store that looks for same-people groups among the rooms now, as
    /// one does when the app starts.
    void restartStore() {
      MergedContactsStore.disposeFor(client);
      store = MergedContactsStore.forClient(client);
    }

    for (final listed in [false, true]) {
      test('can join a group${listed ? ', though m.direct lists it' : ''}', () {
        final squad = chat('!squad:x', 'Squad Goals', 'iMessage');
        final nick = person('Nick', 'iMessage');
        final xbox = xboxGroup('!xg:x', listed: listed);
        final p = plan(squad, xbox);
        expect(p, isNotNull);
        expect(p!.isGroup, isTrue);
        expect(p.obstacle, isNull);
        expect(p.names, NameMatch.different);
        expect(p.needsConfirmation, isTrue);
        expect(plan(nick, xbox), isNull, reason: 'not one-to-one');
      });
    }

    test('two with the same people join as one', () async {
      final squad = chat('!squad:x', 'Squad Goals', 'iMessage');
      xboxGroup('!xg1:x');
      final second = xboxGroup('!xg2:x');
      restartStore();
      expect(store.contactForRoom(second.id)?.automatic, isTrue);
      final p = plan(squad, second)!;
      expect(p.incoming.map((room) => room.id).toSet(), {'!xg1:x', '!xg2:x'});
      expect(p.obstacle, isNull);
      expect(p.needsConfirmation, isTrue);
      final (result, id) = await joinChat(squad, p);
      expect(result, JoinResult.joined);
      expect(store.contactById(id!)!.rooms.toSet(), {
        '!squad:x',
        '!xg1:x',
        '!xg2:x',
      });
    });

    test('two on one network with different people stay refused', () async {
      final squad = chat('!squad:x', 'Squad Goals', 'iMessage');
      xboxGroup('!xg1:x');
      xboxGroup('!xg2:x', people: {...xboxPeople, '@xbox_4:x': 'Mia'});
      await store.merge(['!xg1:x', '!xg2:x']);
      final p = plan(squad, client.getRoomById('!xg2:x')!)!;
      expect(p.obstacle, JoinObstacle.networkTwice);
      expect(p.obstacleNetwork!.name, 'Xbox');
    });
  });

  group('one room per network', () {
    test('a taken network is an obstacle', () {
      final nick = person('Nick', 'Alpha');
      final p = plan(nick, person('Mia', 'Alpha'))!;
      expect(p.obstacle, JoinObstacle.networkTaken);
      expect(p.obstacleNetwork!.name, 'Alpha');
    });

    test('is checked again when merging', () async {
      final nick = person('Nick', 'Alpha');
      final wolf = person('Wolf', 'Beta');
      final approved = plan(nick, wolf)!;
      // Another device joins Nick with someone else on Wolf's network.
      await store.merge([nick.id, person('Nick', 'Beta').id]);
      expect(await joinChat(nick, approved), (JoinResult.changed, null));
      expect(store.contactForRoom(wolf.id), isNull);
    });

    test('a single plan whose network is taken merges nothing', () async {
      final nick = person('Nick', 'Alpha');
      final other = person('Mia', 'Alpha');
      expect(await joinChat(nick, plan(nick, other)!), (
        JoinResult.changed,
        null,
      ));
      expect(client.accountDataWrites, isEmpty);
    });
  });

  group('a chat of another contact', () {
    late Room nick, mia, mia2;
    setUp(() async {
      nick = person('Nick', 'Alpha', tel: '+14045550101');
      mia = person('Mia', 'Beta', tel: '+14045550101');
      mia2 = person('Mia on G', 'Gamma');
      await store.merge([mia.id, mia2.id], name: 'Mia Shadow');
    });

    test('brings that contact whole, and only after asking', () async {
      final p = plan(nick, mia2)!;
      expect(p.from!.displayName(), 'Mia Shadow');
      expect(p.incoming, [mia, mia2]);
      expect(p.identifiers, IdentifierMatch.common);
      expect(p.needsConfirmation, isTrue);
      final (result, id) = await joinChat(nick, p);
      expect(result, JoinResult.joined);
      expect(store.contactById(id!)!.rooms, [nick.id, mia.id, mia2.id]);
      expect(store.contacts, hasLength(1));
    });

    test('is refused when any of its rooms is on a taken network', () async {
      await store.merge([nick.id, person('Nick', 'Gamma').id]);
      final p = plan(nick, mia)!;
      expect(p.obstacle, JoinObstacle.networkTaken);
      expect(p.obstacleNetwork!.name, 'Gamma');
    });

    test('is refused when it has two rooms on one network', () async {
      final a = person('Zoe', 'Beta'), b = person('Zoe', 'Beta');
      await store.merge([a.id, b.id]);
      expect(plan(nick, a)!.obstacle, JoinObstacle.networkTwice);
    });

    test('that gained a room since is not joined', () async {
      final p = plan(nick, mia)!;
      await store.merge([person('Mia', 'Delta').id], intoContactId: p.from!.id);
      expect((await joinChat(nick, p)).$1, JoinResult.changed);
      expect(store.contactForRoom(nick.id), isNull);
    });

    test('is listed once', () {
      final rows = ChatJoinRules.of(nick).plans();
      expect(rows.where((p) => p.from != null), hasLength(1));
    });

    test('unmerging separates every chat and does not bring it back', () async {
      final (_, id) = await joinChat(nick, plan(nick, mia)!);
      await store.unmerge(id!);
      expect(store.contacts, isEmpty);
    });
  });

  group('the network the next reply goes out on', () {
    String route(MergedContact contact) => SendRouter.contact(
      contact.entry,
      lastReceivedRoomId: contact.lastReceivedRoom?.id,
    ).newMessageRoomId;

    test('stays that of a single chat', () async {
      final nick = person('Nick', 'Alpha');
      final wolf = person('Wolf', 'Beta');
      wolf.lastEvent!.originServerTs = DateTime(2027);
      await joinChat(nick, plan(nick, wolf)!);
      expect(route(MergedContact.ofRoom(client, nick.id)!), nick.id);
    });

    test('stays that of a contact on its preferred network', () async {
      final nick = person('Nick', 'Alpha');
      final second = person('Nick', 'Beta');
      final id = await store.merge([nick.id, second.id]);
      await store.setSendVia(id, second.id);
      final wolf = person('Wolf', 'Gamma');
      wolf.lastEvent!.originServerTs = DateTime(2027);
      await joinChat(nick, plan(nick, wolf)!);
      expect(route(MergedContact.ofRoom(client, nick.id)!), second.id);
    });

    test('follows the newest message where the contact is set to', () async {
      final nick = person('Nick', 'Alpha');
      final second = person('Nick', 'Beta');
      final id = await store.merge([nick.id, second.id]);
      await store.setSendMode(id, .lastReceived);
      final wolf = person('Wolf', 'Gamma');
      wolf.lastEvent!.originServerTs = DateTime(2027);
      await joinChat(nick, plan(nick, wolf)!);
      expect(route(MergedContact.ofRoom(client, nick.id)!), wolf.id);
    });
  });

  group('a pair the user said is not the same', () {
    test('is asked about whatever matches, and cleared once joined', () async {
      final nick = person('Nick', 'Alpha', tel: '+14045550101');
      final nick2 = person('Nick', 'Beta', tel: '+14045550101');
      await store.dismissSuggestions([(nick.id, nick2.id), ('!p:x', '!q:x')]);
      final p = plan(nick, nick2)!;
      expect(p.dismissed, isTrue);
      expect(p.needsConfirmation, isTrue);
      expect(store.stored.dismissedSuggestions, hasLength(2));
      await joinChat(nick, p);
      expect(store.stored.dismissedSuggestions, [
        ['!p:x', '!q:x'],
      ]);
    });

    test('stays so when the join fails', () async {
      final nick = person('Nick', 'Alpha');
      final nick2 = person('Nick', 'Beta');
      await store.dismissSuggestion(nick.id, nick2.id);
      final approved = plan(nick, nick2)!;
      await store.merge([nick.id, person('Nick', 'Beta').id]);
      await joinChat(nick, approved);
      expect(store.stored.dismissedSuggestions, hasLength(1));
    });
  });

  test('joining stores no identifier', () async {
    final nick = person('Nick', 'Alpha', tel: '+14045550101');
    final wolf = person('Wolf', 'Beta', tel: '+14045550101');
    final (_, id) = await joinChat(nick, plan(nick, wolf)!);
    expect(store.contactById(id!)!.identifier, isNull);
  });

  test('joining and unmerging touch nothing of the rooms', () async {
    final nick = person('Nick', 'Alpha') as FakeChatListRoom..pin(0.3);
    final wolf = person('Wolf', 'Beta') as FakeChatListRoom
      ..notificationCount = 4;
    (String, bool, int, PushRuleState, bool) look(Room room) => (
      room.getLocalizedDisplayname(),
      room.isFavourite,
      room.notificationCount,
      room.pushRuleState,
      room.markedUnread,
    );
    final before = [look(nick), look(wolf)];
    final (_, id) = await joinChat(nick, plan(nick, wolf)!);
    await store.unmerge(id!);
    expect([look(nick), look(wolf)], before);
    expect([...nick.calls, ...wolf.calls], isEmpty);
    expect(store.contacts, isEmpty);
    expect(client.accountDataWrites.toSet(), {'im.fluffychat.merged_contacts'});
  });

  test('a room shown on its own joins into the contact it is in', () async {
    final nick = person('Nick', 'Alpha');
    final id = await store.merge([nick.id, person('Nick', 'Beta').id]);
    final wolf = person('Wolf', 'Gamma');
    final (_, joined) = await joinChat(nick, plan(nick, wolf)!);
    expect(joined, id);
    expect(store.contactById(id)!.rooms, hasLength(3));
  });
}
