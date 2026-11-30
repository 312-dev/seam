// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

// ignore_for_file: depend_on_referenced_packages

import 'package:fluffychat/utils/merged_contacts/model.dart';
import 'package:fluffychat/widgets/merged_contacts/manage_merged_contact_sheet.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../pages/chat_list/chat_list_fakes.dart';
import 'online_status_harness.dart';

/// The Online status section of a merged contact's sheet.
void main() {
  late OnlineStatusFixture sam;

  setUp(() async => sam = await OnlineStatusFixture.create());
  tearDown(() => tearDownFakeChatList(sam.client));

  Future<void> open(WidgetTester tester) async {
    await sam.show(tester, const ManageMergedContactSheet(contactId: 'c_1'));
    // Every section on screen at once.
    tester.view.physicalSize = const Size(411 * 2, 1400 * 2);
    await sam.settle(tester);
  }

  final rows = find.byType(RadioListTile<String>);

  Finder row(String title) =>
      find.ancestor(of: find.text(title), matching: rows);

  RadioListTile<String> tile(WidgetTester tester, String title) =>
      tester.widget(row(title));

  String? selected(WidgetTester tester) => tester
      .widget<RadioGroup<String>>(
        find.ancestor(
          of: rows.first,
          matching: find.byType(RadioGroup<String>),
        ),
      )
      .groupValue;

  Object? stored() =>
      ((sam
                  .client
                  .accountData[MergedContactsData.accountDataType]!
                  .content['contacts']
              as Map)['c_1']
          as Map)['online_status'];

  testWidgets('sits between Networks and When they write', (tester) async {
    sam.link();
    await open(tester);
    final tops = [
      for (final text in [
        'Networks',
        'Add a chat',
        'Online status',
        "Network I'm viewing",
        "Don't show",
        'When they write',
      ])
        tester.getTopLeft(find.text(text)).dy,
    ];
    expect(tops, orderedEquals([...tops]..sort()));
    expect(rows, findsNWidgets(4));
    expect(selected(tester), tile(tester, "Network I'm viewing").value);
    expect(find.text('Blank when it has no online status'), findsOneWidget);
  });

  testWidgets('a network without online status cannot be picked', (
    tester,
  ) async {
    sam.link();
    await open(tester);
    expect(tile(tester, 'iMessage').enabled, isFalse);
    expect(
      find.descendant(
        of: row('iMessage'),
        matching: find.text('No online status'),
      ),
      findsOneWidget,
    );
    expect(tile(tester, 'Xbox').enabled, isTrue);
    expect(tile(tester, 'Xbox').subtitle, isNull);
    await tester.tap(row('iMessage'), warnIfMissed: false);
    await sam.settle(tester);
    expect(stored(), isNull);
  });

  testWidgets('a tap saves', (tester) async {
    sam.link();
    await open(tester);
    for (final (title, value) in [
      ('Xbox', '!xbox:x'),
      ("Don't show", 'hidden'),
      ("Network I'm viewing", null),
    ]) {
      await tester.tap(row(title));
      await sam.settle(tester);
      expect(stored(), value);
      expect(selected(tester), tile(tester, title).value);
    }
  });

  testWidgets('a room that is gone selects the default', (tester) async {
    sam.link(onlineStatus: '!gone:x');
    await open(tester);
    expect(selected(tester), tile(tester, "Network I'm viewing").value);
  });

  testWidgets('two chats on one network are told apart', (tester) async {
    sam.addChat('!xbox2:x', 'SamPlays', '@xbox_43:x', 'Xbox');
    sam.client.rooms.removeWhere((room) => room.id == '!sp-xb:x');
    addFakeSpace(sam.client, '!sp-xb:x', 'Xbox', ['!xbox:x', '!xbox2:x']);
    sam.link(rooms: ['!imsg:x', '!xbox:x', '!xbox2:x']);
    await open(tester);
    expect(row('Xbox'), findsNWidgets(2));
    expect(
      find.descendant(of: rows, matching: find.text('SamPlays')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: rows, matching: find.text('Sam Example')),
      findsOneWidget,
    );
    await tester.tap(row('SamPlays'));
    await sam.settle(tester);
    expect(stored(), '!xbox2:x');
  });

  testWidgets('is hidden when no network has online status', (tester) async {
    sam.addChat('!tg:x', 'Sam Example', '@telegram_1:x', 'Telegram');
    sam.link(rooms: ['!imsg:x', '!tg:x']);
    await open(tester);
    expect(find.text('When they write'), findsOneWidget);
    expect(find.text('Online status'), findsNothing);
    expect(rows, findsNothing);
  });

  testWidgets('is hidden for groups', (tester) async {
    sam.addChat('!g1:x', 'Squad', null, 'Xbox');
    sam.addChat('!g2:x', 'Squad', null, 'iMessage');
    sam.link(rooms: ['!g1:x', '!g2:x'], sendVia: '!g1:x');
    await open(tester);
    expect(find.text('When they write'), findsOneWidget);
    expect(find.text('Online status'), findsNothing);
  });
}
