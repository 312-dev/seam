// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/utils/merged_contacts/merged_contact.dart';
import 'package:fluffychat/utils/merged_contacts/model.dart';
import 'package:fluffychat/utils/merged_contacts/store.dart';
import 'package:fluffychat/utils/online_status.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:matrix/matrix.dart';

import '../pages/chat_list/chat_list_fakes.dart';
import 'merged_contacts/fake_rooms.dart' show setMergedContacts;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late FakeChatListClient client;
  late Room imessage;
  late Room xbox;

  Room chat(String id, String ghost, String bot, String network) {
    final room = addFakeChat(client, id, 'Sam Example', partner: ghost);
    addFakeBridge(room, bot: bot, network: network);
    return room;
  }

  Room xboxChat(String id, String ghost) =>
      chat(id, ghost, '@xboxbot:x', 'Xbox');

  MergedContact contact({String? onlineStatus, List<String>? rooms}) {
    setMergedContacts(client, {
      'c_1': {
        'rooms': rooms ?? ['!imsg:x', '!xbox:x'],
        'updated': 1,
        'online_status': ?onlineStatus,
      },
    });
    MergedContactsStore.disposeFor(client);
    return MergedContact.ofRoom(client, '!imsg:x')!;
  }

  setUp(() async {
    client = await setUpFakeChatList('online status');
    imessage = chat(
      '!imsg:x',
      '@imessage_tel=3a+15555550123:x',
      '@imessagebot:x',
      'iMessage',
    );
    xbox = xboxChat('!xbox:x', '@xbox_42:x');
  });

  tearDown(() => tearDownFakeChatList(client));

  List<(String, String, bool)> sources(Room viewed, [MergedContact? contact]) =>
      [
        for (final source in OnlineStatus.sourcesFor(viewed, contact))
          (source.room.id, source.userId, source.elsewhere),
      ];

  /// The first source, the only one of most contacts here.
  (String, String, bool)? source(Room viewed, [MergedContact? contact]) =>
      sources(viewed, contact).firstOrNull;

  group('source', () {
    test('the capability list is Xbox alone', () {
      expect(OnlineStatus.supportedNetworks, {'xbox'});
    });

    test('a chat on one network shows its own', () {
      expect(source(xbox), ('!xbox:x', '@xbox_42:x', false));
      expect(source(imessage), isNull);
    });

    test('is by default the network that has one', () {
      final merged = contact();
      expect(sources(imessage, merged), [('!xbox:x', '@xbox_42:x', true)]);
      expect(sources(xbox, merged), [('!xbox:x', '@xbox_42:x', false)]);
    });

    test('puts the network viewed first, then the contact\'s order', () {
      OnlineStatus.supportedNetworks = {'xbox', 'telegram', 'imessage'};
      addTearDown(
        () => OnlineStatus.supportedNetworks = OnlineStatus.defaultNetworks,
      );
      final telegram = chat('!tg:x', '@telegram_1:x', '@telegrambot:x', 'TG');
      xboxChat('!xbox2:x', '@xbox_43:x');
      final merged = contact(
        rooms: ['!imsg:x', '!tg:x', '!xbox:x', '!xbox2:x'],
      );
      List<String> order(Room viewed) => [
        for (final (id, _, _) in sources(viewed, merged)) id,
      ];
      expect(order(imessage), ['!imsg:x', '!tg:x', '!xbox:x', '!xbox2:x']);
      expect(order(telegram), ['!tg:x', '!imsg:x', '!xbox:x', '!xbox2:x']);
      expect(order(client.getRoomById('!xbox2:x')!), [
        '!xbox2:x',
        '!xbox:x',
        '!imsg:x',
        '!tg:x',
      ]);
    });

    test('a chosen network is the only one', () {
      xboxChat('!xbox2:x', '@xbox_43:x');
      final merged = contact(
        onlineStatus: '!xbox:x',
        rooms: ['!imsg:x', '!xbox:x', '!xbox2:x'],
      );
      expect(sources(imessage, merged), [('!xbox:x', '@xbox_42:x', true)]);
    });

    test('a pinned network stays, named when another is viewed', () {
      final merged = contact(onlineStatus: '!xbox:x');
      expect(source(imessage, merged), ('!xbox:x', '@xbox_42:x', true));
      expect(source(xbox, merged), ('!xbox:x', '@xbox_42:x', false));
    });

    test('a pinned room on the network viewed is not elsewhere', () {
      xboxChat('!xbox2:x', '@xbox_43:x');
      final merged = contact(
        onlineStatus: '!xbox2:x',
        rooms: ['!imsg:x', '!xbox:x', '!xbox2:x'],
      );
      expect(source(xbox, merged), ('!xbox2:x', '@xbox_43:x', false));
    });

    test('a pinned network without online status is blank', () {
      final merged = contact(onlineStatus: '!imsg:x');
      expect(source(xbox, merged), isNull);
    });

    test('hidden shows none', () {
      final merged = contact(
        onlineStatus: MergedContactEntry.onlineStatusHidden,
      );
      expect(source(xbox, merged), isNull);
    });

    test('a pinned room no longer in the contact is automatic', () {
      for (final gone in ['!gone:x', '!other:x']) {
        final merged = contact(onlineStatus: gone);
        expect(merged.entry.onlineStatus, isNull);
        expect(source(xbox, merged), ('!xbox:x', '@xbox_42:x', false));
        expect(source(imessage, merged), ('!xbox:x', '@xbox_42:x', true));
      }
      // Also before the store has looked again.
      final stale = MergedContact.fromRooms(
        const MergedContactEntry(
          id: 'c_1',
          rooms: ['!imsg:x', '!xbox:x'],
          updated: 1,
          onlineStatus: '!gone:x',
        ),
        [imessage, xbox],
      );
      expect(source(xbox, stale), ('!xbox:x', '@xbox_42:x', false));
    });

    test('a group shows none', () {
      final group = addFakeChat(client, '!grp:x', 'Squad');
      addFakeBridge(group, bot: '@xboxbot:x', network: 'Xbox');
      expect(source(group), isNull);
      // m.direct lists it, but the bridge says it is a group.
      final listed = addFakeChat(
        client,
        '!listed:x',
        'Squad',
        partner: '@xbox_44:x',
      );
      listed.setState(
        StrippedStateEvent(
          type: 'm.bridge',
          content: {'bridgebot': '@xboxbot:x', 'com.beeper.room_type': 'group'},
          senderId: '@xboxbot:x',
          stateKey: 'x',
        ),
      );
      expect(source(listed), isNull);
      // Nor can it be picked, or pinned.
      expect(OnlineStatus.supports(listed), isFalse);
      final merged = contact(
        onlineStatus: '!listed:x',
        rooms: ['!imsg:x', '!listed:x'],
      );
      expect(source(imessage, merged), isNull);
      expect(OnlineStatus.canChooseFor(merged), isFalse);
    });

    test('a Matrix user named like a ghost has none', () {
      final plain = addFakeChat(
        client,
        '!plain:x',
        'Xbox fan',
        partner: '@xbox_fan:other',
      );
      expect(source(plain), isNull);
    });

    test('a chat only the bridge calls one-to-one has one', () {
      final room = addFakeChat(client, '!dm:x', 'Sam Example');
      room.setState(
        StrippedStateEvent(
          type: 'm.bridge',
          content: {'bridgebot': '@xboxbot:x', 'com.beeper.room_type': 'dm'},
          senderId: '@xboxbot:x',
          stateKey: 'x',
        ),
      );
      expect(source(room), ('!dm:x', '@someone:x', false));
    });
  });

  group('pick', () {
    late MergedContact merged;
    setUp(() {
      xboxChat('!xbox2:x', '@xbox_43:x');
      merged = contact(rooms: ['!imsg:x', '!xbox:x', '!xbox2:x']);
    });

    String? picked(
      PresenceType? first,
      PresenceType? second, [
      String viewed = '!imsg:x',
    ]) => OnlineStatus.pick(
      OnlineStatus.sourcesFor(client.getRoomById(viewed)!, merged),
      {
        for (final (user, type) in [
          ('@xbox_42:x', first),
          ('@xbox_43:x', second),
        ])
          if (type != null) user: CachedPresence(type, null, null, null, user),
      },
    )?.source.room.id;

    test('online beats away beats offline, whichever comes first', () {
      const online = PresenceType.online;
      const away = PresenceType.unavailable;
      const offline = PresenceType.offline;
      expect(picked(away, online), '!xbox2:x');
      expect(picked(online, away), '!xbox:x');
      expect(picked(offline, away), '!xbox2:x');
      expect(picked(null, away), '!xbox2:x');
      expect(picked(offline, offline), isNull);
      expect(picked(null, null), isNull);
    });

    test('a tie goes to the network viewed, then the contact\'s order', () {
      for (final type in [PresenceType.online, PresenceType.unavailable]) {
        expect(picked(type, type), '!xbox:x');
        expect(picked(type, type, '!xbox2:x'), '!xbox2:x');
      }
    });
  });

  group('line', () {
    late L10n l10n;
    setUpAll(() async => l10n = await L10n.delegate.load(const Locale('en')));

    String? line(PresenceType? type, {String? status, String? network}) =>
        OnlineStatus.lineFor(
          l10n,
          type == null
              ? null
              : CachedPresence(type, null, status, null, '@xbox_42:x'),
          network: network,
        );

    test('online', () {
      expect(line(PresenceType.online), 'Online');
      expect(line(PresenceType.online, network: 'Xbox'), 'Online on Xbox');
    });

    test('away, whatever the game', () {
      expect(line(PresenceType.unavailable), 'Away');
      expect(line(PresenceType.unavailable, status: 'Halo'), 'Away');
      expect(
        line(PresenceType.unavailable, status: 'Halo', network: 'Xbox'),
        'Away on Xbox',
      );
    });

    test('playing', () {
      expect(line(PresenceType.online, status: 'Halo'), 'Playing Halo');
      expect(
        line(PresenceType.online, status: 'Halo', network: 'Xbox'),
        'Playing Halo on Xbox',
      );
    });

    test('offline or unknown has none', () {
      expect(line(PresenceType.offline, status: 'Halo'), isNull);
      expect(line(null), isNull);
    });

    test('the header shortens a game elsewhere, and nothing else', () {
      for (final (type, status, network, line) in [
        (
          PresenceType.online,
          ' a \n b ',
          'Xbox',
          (start: 'Playing ', game: 'a b', end: ' on Xbox'),
        ),
        (
          PresenceType.online,
          'Halo',
          null,
          (start: '', game: 'Playing Halo', end: ''),
        ),
        (
          PresenceType.online,
          '',
          'Xbox',
          (start: '', game: 'Online on Xbox', end: ''),
        ),
        (
          PresenceType.unavailable,
          'Halo',
          'Xbox',
          (start: '', game: 'Away on Xbox', end: ''),
        ),
      ]) {
        expect(
          OnlineStatus.headerLineFor(
            l10n,
            CachedPresence(type, null, status, null, '@xbox_42:x'),
            network: network,
          ),
          line,
        );
      }
      expect(OnlineStatus.headerLineFor(l10n, null, network: 'Xbox'), isNull);
    });

    test('the game is put on one line', () {
      for (final (raw, shown) in [
        (' Sea\n of \t\r\nThieves ', 'Playing Sea of Thieves'),
        ('Halo\u2028\u2029Infinite', 'Playing Halo Infinite'),
        ('Halo\u0000\u202e\u200b', 'Playing Halo'),
        ('a \u200b b', 'Playing a b'),
        ('<b>{game}</b>', 'Playing <b>{game}</b>'),
        (r'$game', r'Playing $game'),
        ('  \n', 'Online'),
        ('\u200b\u202e', 'Online'),
        ('', 'Online'),
      ]) {
        expect(line(PresenceType.online, status: raw), shown, reason: raw);
      }
    });
  });
}
