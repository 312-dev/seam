// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:fluffychat/utils/merged_contacts/merge_rules.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:matrix/matrix.dart';

import '../../pages/chat_list/chat_list_fakes.dart';

void main() {
  late FakeChatListClient client;

  setUp(() async {
    client = await setUpFakeChatList('merge rules');
  });

  tearDown(() => tearDownFakeChatList(client));

  var spaces = 0;

  /// A one-to-one chat with [partner] in the space of [network].
  Room chat(String id, String partner, String network) {
    final room = addFakeChat(client, id, 'Dana', partner: partner);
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
    return room;
  }

  test('one-to-one chats sharing an email address can be merged', () {
    final imessage = chat(
      '!im:x',
      '@imessage_mailto=3adana=40example.com:x',
      'iMessage',
    );
    final email = chat(
      '!em:x',
      '@email_mailto=3adana=40example.com:x',
      'Email',
    );
    expect(mergeCandidateTest(client, [imessage])(email), isTrue);
    expect(mergeCandidateTest(client, [email])(imessage), isTrue);
  });

  test('one-to-one chats sharing a phone number can still be merged', () {
    final imessage = chat(
      '!im:x',
      '@imessage_tel=3a+15550100042:x',
      'iMessage',
    );
    final sms = chat('!sms:x', '@sms_tel=3a+15550100042:x', 'SMS');
    expect(mergeCandidateTest(client, [imessage])(sms), isTrue);
  });

  test('different addresses are not merged', () {
    final imessage = chat(
      '!im:x',
      '@imessage_mailto=3adana=40example.com:x',
      'iMessage',
    );
    final email = chat('!em:x', '@email_mailto=3asam=40example.com:x', 'Email');
    expect(mergeCandidateTest(client, [imessage])(email), isFalse);
  });

  test('two chats on the same network are not merged', () {
    final a = chat('!a:x', '@email_mailto=3adana=40example.com:x', 'Email');
    final b = chat('!b:x', '@email_mailto=3adana=40example.com:x', 'Email');
    expect(mergeCandidateTest(client, [a])(b), isFalse);
  });
}
