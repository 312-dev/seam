// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:fluffychat/utils/bridge_provisioning.dart';
import 'package:fluffychat/utils/new_chat/new_chat_people.dart';
import 'package:flutter_test/flutter_test.dart';

BridgeInfo _bridge(String name, {String? space}) => BridgeInfo(
  name: name,
  networkId: name,
  displayName: name.toUpperCase(),
  icon: null,
  loginId: 'login-$name',
  spaceRoomId: space,
);

void main() {
  group('typedPhoneNumber', () {
    test('accepts the ways people type a number', () {
      expect(typedPhoneNumber('404 555 1234'), '+14045551234');
      expect(typedPhoneNumber('(404) 555-1234'), '+14045551234');
      expect(typedPhoneNumber('+1 404.555.1234'), '+14045551234');
      expect(typedPhoneNumber('+44 20 7946 0958'), '+442079460958');
      expect(typedPhoneNumber(' 14045551234 '), '+14045551234');
    });

    test('rejects names, IDs, short codes and partial numbers', () {
      expect(typedPhoneNumber('alice'), isNull);
      expect(typedPhoneNumber('@alice:example.com'), isNull);
      expect(typedPhoneNumber('83356'), isNull);
      expect(typedPhoneNumber('404 555'), isNull);
      expect(typedPhoneNumber('404555123'), isNull);
      expect(typedPhoneNumber('call 4045551234'), isNull);
      expect(typedPhoneNumber(''), isNull);
    });

    test('needs a + outside the US and Canada', () {
      expect(typedPhoneNumber('4045551234', defaultRegion: 'other'), isNull);
      expect(
        typedPhoneNumber('+4045551234', defaultRegion: 'other'),
        '+4045551234',
      );
    });
  });

  test('personName drops names that name nobody', () {
    for (final name in [
      null,
      '',
      '   ',
      '(LinkedIn)',
      ' (LinkedIn)',
      '  (LinkedIn)  ',
      '()',
    ]) {
      expect(personName(name), isNull, reason: '"$name"');
    }
    expect(personName('Priya Raman (LinkedIn)'), 'Priya Raman (LinkedIn)');
    expect(personName('(LinkedIn) Priya'), '(LinkedIn) Priya');
    expect(personName('runnerkid#777'), 'runnerkid#777');
  });

  test('fullerWith keeps a real name over a bare network label', () {
    const named = BridgeUser(id: '1', name: 'Priya Raman (LinkedIn)');
    final labelled = BridgeUser(
      id: '1',
      name: ' (LinkedIn)',
      avatarUrl: Uri.parse('mxc://hs/p'),
      mxid: '@linkedin_1:hs',
    );
    expect(labelled.fullerWith(named).name, 'Priya Raman (LinkedIn)');
    expect(named.fullerWith(labelled).name, 'Priya Raman (LinkedIn)');
    expect(named.fullerWith(labelled).mxid, '@linkedin_1:hs');
  });

  group('matchesPersonQuery', () {
    test('matches the name, an email or the digits of a number', () {
      expect(matchesPersonQuery('ali', name: 'Alice'), isTrue);
      expect(
        matchesPersonQuery('bob@', name: 'X', emails: ['bob@example.com']),
        isTrue,
      );
      expect(
        matchesPersonQuery('555-12', name: 'X', phones: ['+14045551234']),
        isTrue,
      );
      expect(matchesPersonQuery('99', name: 'X', phones: ['+199']), isFalse);
      expect(matchesPersonQuery('', name: 'Alice'), isFalse);
    });

    test('a classic gamertag matches the modern one, in any case', () {
      expect(matchesPersonQuery('runnerkid777', name: 'runnerkid#777'), isTrue);
      expect(matchesPersonQuery('RunnerKid#77', name: 'runnerkid#777'), isTrue);
      expect(matchesPersonQuery('kid7', name: 'runnerkid#777'), isTrue);
      expect(matchesPersonQuery('#7', name: 'runnerkid#777'), isTrue);
      expect(matchesPersonQuery('#', name: 'runnerkid#777'), isTrue);
      expect(matchesPersonQuery('runnerkid8', name: 'runnerkid#777'), isFalse);
      expect(matchesPersonQuery('#', name: 'Alice'), isFalse);
    });

    test('nameContains leaves out # on both sides, and only there', () {
      expect(nameContains('Quick#5150', 'quick5150'), isTrue);
      expect(nameContains('quick5150', 'quick#5150'), isTrue);
      expect(nameContains('Quick#5150', '#5'), isTrue);
      expect(nameContains('Quick#5150', 'quick 5150'), isFalse);
      expect(nameContains('Quick', '#'), isFalse);
    });

    test('matches a handle as it matches the name', () {
      expect(
        matchesPersonQuery(
          'runnerkid777',
          name: 'Runner',
          handles: ['runnerkid#777'],
        ),
        isTrue,
      );
      expect(
        matchesPersonQuery('walker', name: 'Runner', handles: ['runnerkid']),
        isFalse,
      );
    });

    test('numbers and emails match as before, without ignoring #', () {
      expect(
        matchesPersonQuery('bob#', name: 'X', emails: ['bob@example.com']),
        isFalse,
      );
      expect(
        matchesPersonQuery('404#555', name: 'X', phones: ['+14045551234']),
        isFalse,
      );
    });
  });

  group('mergeNewChatPeople', () {
    final gmessages = _bridge('gmessages', space: '!gm-space:hs');

    test('a row per chat and bridge contact on different networks, even '
        'when they share a number; an address book entry joins the one row '
        'with its number', () {
      final people = mergeNewChatPeople<String>(
        query: 'ali',
        chats: [
          const ChatPersonInput(
            chat: '!alice-imessage:hs',
            name: 'Alice',
            phone: '+14045551234',
            userIds: ['@imessage_tel=3a+14045551234:hs'],
            networks: [NetworkRef(key: '!imsg-space:hs', name: 'iMessage')],
          ),
        ],
        bridgeContacts: [
          BridgeContactInput(
            gmessages,
            const BridgeUser(
              id: 'c1',
              name: 'Alice Smith',
              identifiers: ['tel:(404) 555-1234'],
              mxid: '@gmessages_1.1:hs',
            ),
          ),
          BridgeContactInput(
            gmessages,
            const BridgeUser(
              id: 'c2',
              name: 'Alina',
              identifiers: ['tel:+15551230000'],
            ),
          ),
        ],
        phoneBook: const [
          PhoneBookEntry(name: 'Alice S', phones: ['404-555-1234']),
          PhoneBookEntry(
            name: 'Alina Phone',
            phones: ['+1 555 123 0000'],
            emails: ['ALINA@example.com'],
          ),
          PhoneBookEntry(name: 'Alix', emails: ['alix@example.com']),
          PhoneBookEntry(name: 'Alvin'),
        ],
      );

      // The iMessage chat and the Google Messages contact share a number
      // but are on different networks and not linked: two rows, and Alice
      // S, with the number both have, a third. Alina Phone has the number
      // of Alina alone and joins her. The chat first, then the rest by
      // name. Alvin has no number or email.
      expect(people.map((p) => p.name), [
        'Alice',
        'Alice S',
        'Alice Smith',
        'Alina',
        'Alix',
      ]);
      final alice = people[0];
      expect(alice.chat, '!alice-imessage:hs');
      expect(alice.inPhoneBook, isFalse);
      expect(alice.networks.map((n) => n.key), ['!imsg-space:hs']);
      expect(alice.bridgeUsers, isEmpty);
      final aliceSmith = people[2];
      expect(aliceSmith.chat, isNull);
      expect(aliceSmith.phones, ['+14045551234']);
      expect(aliceSmith.networks.map((n) => n.key), ['!gm-space:hs']);
      final alina = people[3];
      expect(alina.chat, isNull);
      expect(alina.inPhoneBook, isTrue);
      expect(alina.onlyInPhoneBook, isFalse);
      expect(alina.phones, ['+15551230000']);
      expect(alina.emails, ['alina@example.com']);
      expect(alina.networks.map((n) => n.name), ['GMESSAGES']);
      expect(people[1].onlyInPhoneBook, isTrue);
    });

    test('a bridge contact joins a chat by ghost ID without a number', () {
      final people = mergeNewChatPeople<String>(
        query: 'bob',
        chats: [
          const ChatPersonInput(
            chat: '!bob:hs',
            name: 'Bob',
            userIds: ['@telegram_42:hs'],
          ),
        ],
        bridgeContacts: [
          BridgeContactInput(
            _bridge('telegram'),
            const BridgeUser(id: '42', name: 'Bob', mxid: '@telegram_42:hs'),
          ),
        ],
      );
      expect(people, hasLength(1));
      expect(people.single.networks.single.key, 'bridge:telegram');
    });

    test('two chats with the same number stay separate', () {
      final people = mergeNewChatPeople<String>(
        query: 'carol',
        chats: const [
          ChatPersonInput(chat: '!a', name: 'Carol', phone: '+14045550000'),
          ChatPersonInput(chat: '!b', name: 'Carol', phone: '+14045550000'),
        ],
      );
      expect(people.map((p) => p.chat), ['!a', '!b']);
    });

    test('a typed number gets its own row unless someone has it', () {
      final unknown = mergeNewChatPeople<String>(query: '404 555 9999');
      expect(unknown.single.typed, isTrue);
      expect(unknown.single.phone, '+14045559999');
      expect(unknown.single.name, '(404) 555-9999');

      final known = mergeNewChatPeople<String>(
        query: '(404) 555-1234',
        phoneBook: const [
          PhoneBookEntry(name: 'Dana', phones: ['+14045551234']),
        ],
      );
      expect(known.single.name, 'Dana');
      expect(known.single.typed, isFalse);
    });

    test('an unnamed phone book entry is shown by its number', () {
      final people = mergeNewChatPeople<String>(
        query: '555',
        phoneBook: const [
          PhoneBookEntry(name: '', phones: ['4045551234']),
        ],
      );
      expect(people.single.name, '(404) 555-1234');
    });

    group('a gamertag on Xbox', () {
      final xbox = _bridge('xbox', space: '!xbox-space:hs');
      const xuid = '2535400000000001';

      test('a classic one finds the friend by name or by handle', () {
        for (final user in const [
          BridgeUser(id: xuid, name: 'runnerkid#777'),
          BridgeUser(
            id: xuid,
            name: 'Runner',
            identifiers: ['xbox:$xuid', 'xbox-gamertag:runnerkid#777'],
          ),
        ]) {
          final people = mergeNewChatPeople<String>(
            query: 'runnerkid777',
            bridgeContacts: [BridgeContactInput(xbox, user)],
          );
          expect(people.map((p) => p.name), [user.name]);
        }
      });

      test('a person the search found is listed though the name does not '
          'match', () {
        final people = mergeNewChatPeople<String>(
          query: 'runner kid',
          foundContacts: [
            BridgeContactInput(
              xbox,
              const BridgeUser(id: xuid, name: 'runnerkid#777'),
            ),
          ],
        );
        expect(people.map((p) => p.name), ['runnerkid#777']);
        expect(people.single.bridgeUsers['xbox']?.id, xuid);
      });

      test('a person both listed and found is one row with the fuller '
          'record', () {
        final people = mergeNewChatPeople<String>(
          query: 'runnerkid',
          bridgeContacts: [
            BridgeContactInput(
              xbox,
              const BridgeUser(
                id: xuid,
                name: 'runnerkid#777',
                dmRoomId: '!dm:hs',
              ),
            ),
          ],
          foundContacts: [
            BridgeContactInput(
              xbox,
              BridgeUser(
                id: xuid,
                name: 'runnerkid#777',
                avatarUrl: Uri.parse('mxc://hs/runnerkid'),
                identifiers: const ['xbox:$xuid'],
              ),
            ),
          ],
        );
        expect(people, hasLength(1));
        final user = people.single.bridgeUsers['xbox']!;
        expect(people.single.avatar, Uri.parse('mxc://hs/runnerkid'));
        expect(user.avatarUrl, Uri.parse('mxc://hs/runnerkid'));
        expect(user.identifiers, ['xbox:$xuid']);
        expect(user.dmRoomId, '!dm:hs');
      });

      test('a contact whose name names nobody goes by its ghost\'s name, '
          'else its number, else is left out', () {
        final linkedin = _bridge('linkedin');
        List<String> rows(String query) => [
          for (final person in mergeNewChatPeople<String>(
            query: query,
            bridgeContacts: [
              for (final (id, name, identifiers) in [
                ('a', ' (LinkedIn)', const <String>[]),
                ('b', '', const <String>[]),
                ('c', '(LinkedIn)', const ['tel:+14045550188']),
                ('d', '   ', const ['linkedin:ACoAAd']),
              ])
                BridgeContactInput(
                  linkedin,
                  BridgeUser(
                    id: id,
                    name: name,
                    identifiers: identifiers,
                    mxid: '@linkedin_$id:hs',
                  ),
                ),
            ],
            nameOf: (userId) =>
                userId == '@linkedin_a:hs' ? 'Priya Raman' : null,
          ))
            person.name,
        ];
        expect(rows('priya'), ['Priya Raman']);
        expect(rows('linkedin'), isEmpty);
        expect(rows('0188'), ['+14045550188']);
      });

      test('the same id on two bridges is two people', () {
        final people = mergeNewChatPeople<String>(
          query: 'sam',
          bridgeContacts: [
            BridgeContactInput(xbox, const BridgeUser(id: '1', name: 'Sam')),
            BridgeContactInput(
              _bridge('telegram'),
              const BridgeUser(id: '1', name: 'Sam'),
            ),
          ],
        );
        expect(people, hasLength(2));
      });
    });

    test('rows without a chat are sorted by name', () {
      final people = mergeNewChatPeople<String>(
        query: 'e',
        phoneBook: const [
          PhoneBookEntry(name: 'zed', phones: ['+14045550001']),
          PhoneBookEntry(name: 'Eve', phones: ['+14045550002']),
        ],
      );
      expect(people.map((p) => p.name), ['Eve', 'zed']);
    });
  });

  test('picker order is iMessage, Google Messages, then the rest', () {
    final ordered = orderBridgesForSwitcher([
      _bridge('telegram'),
      _bridge('gmessages'),
      _bridge('linkedin'),
      _bridge('imessage'),
    ]);
    expect(ordered.map((b) => b.name), [
      'imessage',
      'gmessages',
      'telegram',
      'linkedin',
    ]);
  });

  test('identifierForBridge prefers the ghost, then phone, then email', () {
    final person = NewChatPerson<String>('Eve');
    expect(identifierForBridge(person, _bridge('imessage')), isNull);
    person.emails.add('eve@example.com');
    expect(identifierForBridge(person, _bridge('imessage')), 'eve@example.com');
    person.phones.add('+14045551234');
    expect(identifierForBridge(person, _bridge('imessage')), '+14045551234');
    person.bridgeUsers['gmessages'] = const BridgeUser(
      id: '1',
      mxid: '@gmessages_1:hs',
    );
    expect(
      identifierForBridge(person, _bridge('gmessages')),
      '@gmessages_1:hs',
    );
    expect(identifierForBridge(person, _bridge('imessage')), '+14045551234');
  });

  test('identifierForBridge gives Xbox the friend\'s xuid, not the ghost', () {
    final person = NewChatPerson<String>('runnerkid#777');
    person.bridgeUsers['xbox'] = const BridgeUser(
      id: '2535400000000001',
      mxid: '@xbox_2535400000000001:hs',
    );
    expect(identifierForBridge(person, _bridge('xbox')), '2535400000000001');
  });
}
