// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:fluffychat/pages/chat_list/chat_list_header.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../utils/merged_contacts/fake_rooms.dart' show setMergedContacts;
import 'chat_list_fakes.dart';

/// The chat list's search finds a chat named with a modern Xbox gamertag
/// ("runnerkid#777") by the classic one ("runnerkid777"), as New chat does.
void main() {
  late FakeChatListClient client;

  setUp(() async {
    client = await setUpFakeChatList('hash search test');
    addFakeChat(client, '!grp:x', 'Squad Goals');
    addFakeChat(
      client,
      '!runner:x',
      'runnerkid#777',
      partner: '@xbox_2535400000000001:x',
    );
  });

  tearDown(() => tearDownFakeChatList(client));

  /// The chat list on a phone, with [text] typed into its search.
  Future<void> search(WidgetTester tester, String text) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(400, 800);
    addTearDown(tester.view.reset);
    await pumpFakeChatList(tester, client);
    await tester.tap(
      find.descendant(
        of: find.byType(ChatListHeader),
        matching: find.byTooltip('Search'),
      ),
    );
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), text);
    await tester.pumpAndSettle();
  }

  testWidgets('a classic gamertag finds the chat named with the modern one', (
    tester,
  ) async {
    await search(tester, 'RunnerKid777');
    expect(find.text('runnerkid#777'), findsOneWidget);
    expect(find.text('Squad Goals'), findsNothing);
  });

  testWidgets('a merged contact is found by the classic gamertag of one of '
      'its chats', (tester) async {
    addFakeChat(client, '!racer-tg:x', 'Racer Tg', partner: '@telegram_8:x');
    addFakeChat(
      client,
      '!racer-xbox:x',
      'racer#42',
      partner: '@xbox_2535400000000008:x',
    );
    setMergedContacts(client, {
      'c_racer': {
        'rooms': ['!racer-tg:x', '!racer-xbox:x'],
        'send_via': '!racer-tg:x',
        'updated': 1,
      },
    });
    await search(tester, 'racer42');
    expect(find.text('Racer Tg'), findsOneWidget);
    expect(find.text('Squad Goals'), findsNothing);
  });

  testWidgets('names still match as typed, and a different number does not', (
    tester,
  ) async {
    await search(tester, 'squad go');
    expect(find.text('Squad Goals'), findsOneWidget);
    await tester.enterText(find.byType(TextField), 'runnerkid778');
    await tester.pumpAndSettle();
    expect(find.text('runnerkid#777'), findsNothing);
  });
}
