// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pages/new_private_chat/new_private_chat_view.dart';
import 'package:fluffychat/utils/matrix_sdk_extensions/matrix_locals.dart';
import 'package:fluffychat/utils/new_chat/new_chat_people.dart';
import 'package:fluffychat/utils/new_chat/new_chat_search.dart';
import 'package:fluffychat/widgets/avatar.dart';
import 'package:fluffychat/widgets/group_avatar.dart';
import 'package:fluffychat/widgets/matrix.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:matrix/matrix.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../utils/merged_contacts/fake_rooms.dart' show setMergedContacts;
import '../chat_list/chat_list_fakes.dart';

/// A group chat's row in New chat draws the group's members, as its tile in
/// the chat list does, never the initials of its name.
void main() {
  late FakeChatListClient client;
  late MatrixLocals locals;

  setUp(() async {
    client = await setUpFakeChatList('group row avatar');
    // Outside the widget test, whose fake clock would hold the load.
    locals = MatrixLocals(await lookupL10n(const Locale('en')));
  });
  tearDown(() => tearDownFakeChatList(client));

  Room group(String id) {
    final room = addFakeChat(client, id, 'Runners');
    for (final member in ['@xbox_a:x', '@xbox_b:x', '@me:x']) {
      room.setState(
        StrippedStateEvent(
          type: EventTypes.RoomMember,
          content: {'membership': 'join', 'displayname': member},
          senderId: member,
          stateKey: member,
        ),
      );
    }
    return room;
  }

  /// The row New chat shows for the chat of [room].
  Future<void> showRow(WidgetTester tester, Room room) async {
    final prefs = await SharedPreferences.getInstance();
    final chat = existingChatsOf(
      client,
      client.rooms,
      (_) => true,
    ).firstWhere((chat) => chat.room == room || chat.contact != null);
    final person = mergeNewChatPeople<ExistingChat>(
      query: '',
      chats: [chatPersonInput(chat, locals)],
    ).single;
    await tester.pumpWidget(
      Provider<MatrixState>.value(
        value: FakeMatrix(client, prefs),
        // The rows of chats use no app strings, so the app's localizations,
        // which load asynchronously, are left out.
        child: MaterialApp(
          home: Material(
            child: NewChatPersonTile(person: person, onTap: () {}),
          ),
        ),
      ),
    );
  }

  /// Lets the avatars' timers run out once the row is gone.
  Future<void> done(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 11));
  }

  testWidgets('a group chat shows its members', (tester) async {
    await showRow(tester, group('!run:x'));
    expect(find.byType(GroupAvatar), findsOneWidget);
    await done(tester);
  });

  testWidgets('a group merged with the same group on another network shows '
      'its members', (tester) async {
    final xbox = group('!run-xbox:x');
    group('!run-im:x');
    setMergedContacts(client, {
      'c_run': {
        'rooms': ['!run-xbox:x', '!run-im:x'],
        'send_via': '!run-xbox:x',
        'updated': 1,
      },
    });
    await showRow(tester, xbox);
    expect(find.byType(GroupAvatar), findsOneWidget);
    await done(tester);
  });

  testWidgets('a direct chat shows the person\'s avatar', (tester) async {
    await showRow(
      tester,
      addFakeChat(client, '!mia:x', 'Mia', partner: '@mia:x'),
    );
    expect(find.byType(GroupAvatar), findsNothing);
    expect(find.byType(Avatar), findsWidgets);
    await done(tester);
  });
}
