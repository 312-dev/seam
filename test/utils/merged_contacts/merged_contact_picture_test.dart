// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:fluffychat/utils/merged_contacts/merged_contact.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:matrix/matrix.dart';

import 'fake_rooms.dart';

/// A merged contact's picture is the picture of the network the user last
/// talked with them on that has one, then the older networks, else none
/// (their initials). Their address book photo comes before it where a
/// person's picture shows (person_photo_test.dart).
void main() {
  late Client client;

  setUp(() async => client = await fakeMergedClient());

  /// Sal's chats: iMessage two hours ago, Google Messages yesterday, and
  /// Telegram last week, merged into one contact whose default is
  /// [sendVia]; [pictures] by network.
  MergedContact sal(
    Map<String, String?> pictures, {
    String sendVia = 'telegram',
  }) {
    final now = DateTime(2026, 12, 3, 12);
    for (final (network, age) in [
      ('imessage', const Duration(hours: 2)),
      ('gmessages', const Duration(days: 1)),
      ('telegram', const Duration(days: 7)),
    ]) {
      final room = addDirectChat(
        client,
        id: '!sal-$network:x',
        partner: '@${network}_sal:x',
        name: 'Sal',
        lastMessage: 'hi',
        lastMessageTime: now.subtract(age),
      );
      final picture = pictures[network];
      if (picture != null) {
        room.setState(
          StrippedStateEvent(
            type: EventTypes.RoomAvatar,
            content: {'url': picture},
            senderId: '@${network}bot:x',
            stateKey: '',
          ),
        );
      }
    }
    setMergedContacts(client, {
      'c_sal': {
        'rooms': ['!sal-telegram:x', '!sal-gmessages:x', '!sal-imessage:x'],
        'send_via': '!sal-$sendVia:x',
        'updated': 1,
      },
    });
    return MergedContact.ofRoom(client, '!sal-imessage:x')!;
  }

  group('a merged contact\'s picture', () {
    test('is the network last talked on, not the default', () {
      final contact = sal({
        'imessage': 'mxc://x/imessage',
        'gmessages': 'mxc://x/gmessages',
        'telegram': 'mxc://x/telegram',
      });
      expect(contact.avatar, Uri.parse('mxc://x/imessage'));
    });

    test('skips a newer network without a picture for the next one', () {
      final contact = sal({
        'gmessages': 'mxc://x/gmessages',
        'telegram': 'mxc://x/telegram',
      });
      expect(contact.avatar, Uri.parse('mxc://x/gmessages'));
    });

    test('falls back to the oldest network with a picture', () {
      final contact = sal({
        'telegram': 'mxc://x/telegram',
      }, sendVia: 'imessage');
      expect(contact.avatar, Uri.parse('mxc://x/telegram'));
    });

    test('is none, for initials, when no network has one', () {
      expect(sal(const {}).avatar, isNull);
    });
  });
}
