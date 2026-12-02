// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:fluffychat/utils/merged_contacts/contact_identifiers.dart';
import 'package:fluffychat/utils/merged_contacts/same_member.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:matrix/matrix.dart';

import '../../pages/chat_list/chat_list_fakes.dart';

/// The same person in another room of a merged chat: by ID, then by a
/// shared phone number or e-mail address, then by name.
void main() {
  late FakeChatListClient client;
  late Room imessage;
  late Room google;
  const drew = '@imessage_tel=3a+14045550142:x';

  void member(Room room, String id, String name) => room.setState(
    StrippedStateEvent(
      type: EventTypes.RoomMember,
      content: {'membership': 'join', 'displayname': name},
      senderId: id,
      stateKey: id,
    ),
  );

  setUp(() async {
    client = await setUpFakeChatList('same member');
    imessage = addFakeChat(client, '!im:x', 'Squad Goals');
    google = addFakeChat(client, '!gm:x', 'Squad Goals');
    member(imessage, drew, 'Drew Andersen');
  });

  tearDown(() => tearDownFakeChatList(client));

  test('the same user, when they are in both', () {
    member(google, drew, 'Drew Andersen');
    expect(sameMemberIn(google, [imessage, google], drew), drew);
  });

  test('a shared phone number, whatever the names', () {
    member(google, '@gmessages_1.42:x', 'Drew A');
    member(google, '@gmessages_1.43:x', 'Drew Andersen');
    // Google Messages ghosts carry their numbers in their profiles.
    Set<ContactIdentifier> identifiersOf(String id) => {
      ...identifiersFromUserId(id),
      if (id == '@gmessages_1.42:x')
        const ContactIdentifier(IdentifierType.phone, '+14045550142'),
    };
    expect(
      sameMemberIn(
        google,
        [imessage, google],
        drew,
        identifiersOf: identifiersOf,
      ),
      '@gmessages_1.42:x',
    );
  });

  test('the one member with the same name', () {
    member(google, '@gmessages_1.42:x', 'drew andersen');
    member(google, '@gmessages_1.50:x', 'Mia Chen');
    expect(sameMemberIn(google, [imessage, google], drew), '@gmessages_1.42:x');
  });

  test('no one, when two members have the name', () {
    member(google, '@gmessages_1.42:x', 'Drew Andersen');
    member(google, '@gmessages_1.44:x', 'Drew Andersen');
    expect(sameMemberIn(google, [imessage, google], drew), isNull);
  });

  test('no one, when the person is not there', () {
    member(google, '@gmessages_1.50:x', 'Mia Chen');
    expect(sameMemberIn(google, [imessage, google], drew), isNull);
  });
}
