// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:clock/clock.dart';
import 'package:fluffychat/pages/chat_list/category_list_item.dart';
import 'package:fluffychat/pages/chat_list/chat_list.dart';
import 'package:fluffychat/pages/chat_list/chat_list_item.dart';
import 'package:fluffychat/pages/chat_list/move_to_category_sheet.dart';
import 'package:fluffychat/utils/chat_categories/category_list.dart';
import 'package:fluffychat/utils/chat_categories/category_rules.dart';
import 'package:fluffychat/utils/chat_categories/category_settings.dart';
import 'package:fluffychat/utils/chat_categories/sent_counts.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'chat_list_fakes.dart';

void main() {
  late FakeChatListClient client;
  late SentCounts counts;

  /// A text from [sender] over Google Messages, [minutesAgo] old.
  FakeChatListRoom sms(
    String sender,
    String text,
    int minutesAgo, {
    int unread = 0,
  }) {
    final ghost = '@gmessages_$sender:x';
    final room = addFakeChat(
      client,
      '!$sender:x',
      sender,
      partner: ghost,
      notificationCount: unread,
    );
    room.setMessages(
      [text],
      partner: ghost,
      end: clock.now().subtract(Duration(minutes: minutesAgo)),
    );
    return room;
  }

  /// A chat with a person on Matrix, [minutesAgo] old.
  FakeChatListRoom person(String name, int minutesAgo) {
    final partner = '@${name.toLowerCase()}:x';
    final room = addFakeChat(client, '!$name:x', name, partner: partner);
    room.setMessages(
      ['See you soon'],
      partner: partner,
      end: clock.now().subtract(Duration(minutes: minutesAgo)),
    );
    return room;
  }

  setUp(() async {
    client = await setUpFakeChatList('chat list categories test');
    // Nothing sent in any chat, known at once.
    counts = SentCounts(client, history: (room) async => const []);
    ChatCategorizer.debugSetFor(
      client,
      ChatCategorizer(client, sentCounts: counts),
    );
    person('Mom', 1);
    sms('55504', 'FLASH SALE! 40% off today only.', 2, unread: 1);
    person('Jake', 3);
    sms('55505', 'Your order shipped. Track it at track.example', 4);
    sms('55506', 'Your prescription is ready for pickup.', 5, unread: 1);
    sms('55501', 'Your Quillfield Bank code is 482913.', 6, unread: 1);
  });

  tearDown(() => tearDownFakeChatList(client));

  /// The rows of the list from top to bottom: a chat's name, or a
  /// category's in brackets.
  List<String> rows(WidgetTester tester) {
    final found = <(double, String)>[
      for (final element in find.byType(ChatListItem).evaluate())
        (
          tester.getTopLeft(find.byWidget(element.widget)).dy,
          (element.widget as ChatListItem).room.getLocalizedDisplayname(),
        ),
      for (final element in find.byType(CategoryListItem).evaluate())
        (
          tester.getTopLeft(find.byWidget(element.widget)).dy,
          '[${(element.widget as CategoryListItem).category.name}]',
        ),
    ]..sort((a, b) => a.$1.compareTo(b.$1));
    return [for (final (_, name) in found) name];
  }

  testWidgets('texts from businesses fold into one row per category, in '
      'place of the newest chat of each', (tester) async {
    await pumpFakeChatList(tester, client);
    await tester.pumpAndSettle();
    expect(rows(tester), ['Mom', '[offers]', 'Jake', '[updates]', '[codes]']);
    // Two unread chats in Updates, one of them read.
    final updates = tester.widget<CategoryListItem>(
      find.widgetWithText(CategoryListItem, 'Updates'),
    );
    expect(updates.rooms.map((room) => room.id), ['!55505:x', '!55506:x']);
    expect(updates.unreadChats, 1);
    await finishFakeChatList(tester, client);
  });

  testWidgets('the Codes row shows a fresh code with its copy button', (
    tester,
  ) async {
    await pumpFakeChatList(tester, client);
    await tester.pumpAndSettle();
    final codes = find.widgetWithText(CategoryListItem, 'Codes');
    expect(
      find.descendant(of: codes, matching: find.textContaining('Code 482913')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: codes, matching: find.text('Copy "482913"')),
      findsOneWidget,
    );
    await finishFakeChatList(tester, client);
  });

  testWidgets('a category row opens a list of its chats, and back returns '
      'to the whole list', (tester) async {
    await pumpFakeChatList(tester, client);
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(CategoryListItem, 'Updates'));
    await tester.pumpAndSettle();
    expect(rows(tester), ['55505', '55506']);
    expect(find.widgetWithIcon(IconButton, Icons.arrow_back), findsOneWidget);

    await tester.tap(find.widgetWithIcon(IconButton, Icons.arrow_back));
    await tester.pumpAndSettle();
    expect(rows(tester), ['Mom', '[offers]', 'Jake', '[updates]', '[codes]']);
    await finishFakeChatList(tester, client);
  });

  testWidgets('Move to files a chat in the category picked, on every '
      'device', (tester) async {
    await pumpFakeChatList(tester, client);
    await tester.pumpAndSettle();
    final controller = tester.state<ChatListController>(find.byType(ChatList));
    final offer = client.getRoomById('!55504:x')!;
    var moved = false;
    // Not awaited: a pick that changes nothing leaves the sheet open.
    showMoveToCategorySheet(controller, offer).then((_) => moved = true);
    await tester.pumpAndSettle();
    expect(find.text('Move 55504 to'), findsOneWidget);
    expect(find.text('Junk'), findsNothing);
    await tester.tap(find.text('Personal'));
    await tester.pumpAndSettle();
    expect(moved, isTrue);
    expect(client.roomAccountDataWrites.single, startsWith('!55504:x '));
    expect(offer.chatCategoryCorrection, ChatCategory.personal);
    expect(rows(tester), ['Mom', '55504', 'Jake', '[updates]', '[codes]']);
    await finishFakeChatList(tester, client);
  });

  testWidgets('a category switched off lists its chats one by one', (
    tester,
  ) async {
    await ChatCategorySettings.setCategory(client, ChatCategory.offers, false);
    await pumpFakeChatList(tester, client);
    await tester.pumpAndSettle();
    expect(rows(tester), ['Mom', '55504', 'Jake', '[updates]', '[codes]']);
    await finishFakeChatList(tester, client);
  });

  testWidgets('with categories switched off every chat is listed', (
    tester,
  ) async {
    await ChatCategorySettings.setEnabled(client, false);
    await pumpFakeChatList(tester, client);
    await tester.pumpAndSettle();
    expect(find.byType(CategoryListItem), findsNothing);
    expect(rows(tester), ['Mom', '55504', 'Jake', '55505', '55506', '55501']);
    await finishFakeChatList(tester, client);
  });
}
