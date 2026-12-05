// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:fluffychat/utils/chat_categories/category_list.dart';
import 'package:fluffychat/utils/chat_categories/category_rules.dart';
import 'package:fluffychat/utils/chat_categories/category_settings.dart';
import 'package:fluffychat/utils/chat_categories/sent_counts.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:matrix/matrix.dart';

import '../../pages/chat_list/chat_list_fakes.dart';

void main() {
  group('grouping', () {
    const categories = {
      'mom': ChatCategory.personal,
      'pharmacy': ChatCategory.updates,
      'bank code': ChatCategory.codes,
      'jake': ChatCategory.personal,
      'bank': ChatCategory.updates,
      'sale': ChatCategory.offers,
      'old code': ChatCategory.codes,
    };

    String describe(ChatListEntry<String> entry) => switch (entry) {
      ChatEntry(:final chat) => chat,
      CategoryEntry(:final category, :final chats) =>
        '${category.name}[${chats.join(', ')}]',
    };

    test('puts each category where its newest chat was', () {
      final entries = groupByCategory(
        categories.keys.toList(),
        (chat) => categories[chat]!,
      );
      expect(entries.map(describe), [
        'mom',
        'updates[pharmacy, bank]',
        'codes[bank code, old code]',
        'jake',
        'offers[sale]',
      ]);
    });

    test('leaves a list of Personal chats as it is', () {
      final entries = groupByCategory(['a', 'b'], (_) => ChatCategory.personal);
      expect(entries.map(describe), ['a', 'b']);
    });
  });

  group('the category of a chat', () {
    late FakeChatListClient client;
    late SentCounts counts;
    late ChatCategorizer categorizer;
    var sent = 0;

    setUp(() async {
      client = await setUpFakeChatList('chat category list test');
      sent = 0;
      counts = SentCounts(
        client,
        history: (room) async => [
          for (var i = 0; i < sent; i++)
            Event(
              content: {'msgtype': 'm.text', 'body': 'ok'},
              type: EventTypes.Message,
              eventId: '\$sent$i',
              senderId: '@me:x',
              originServerTs: DateTime(2026, 12, 1),
              room: room,
            ),
        ],
      );
      categorizer = ChatCategorizer(client, sentCounts: counts);
    });

    tearDown(() {
      counts.dispose();
      return tearDownFakeChatList(client);
    });

    FakeChatListRoom sms(
      String sender,
      String text, {
      String bridge = 'gmessages',
    }) {
      final ghost = '@${bridge}_${sender.replaceAll(' ', '')}:x';
      final room = addFakeChat(client, '!$sender:x', sender, partner: ghost);
      room.setMessages([text], partner: ghost, end: DateTime(2026, 12, 4));
      return room;
    }

    test('is Personal until the messages sent are counted', () async {
      final room = sms('55504', 'FLASH SALE! 40% off today only.');
      expect(categorizer.categoryOf(room), ChatCategory.personal);
      await counts.ready(room);
      expect(categorizer.categoryOf(room), ChatCategory.offers);
    });

    test('is Personal for a sender the user has written to 3 times', () async {
      sent = 3;
      final room = sms('55504', 'FLASH SALE! 40% off today only.');
      await counts.ready(room);
      expect(categorizer.categoryOf(room), ChatCategory.personal);
    });

    test('is Personal for a chat on a network other than SMS', () async {
      final room = sms(
        '55504',
        'FLASH SALE! 40% off today only.',
        bridge: 'whatsapp',
      );
      await counts.ready(room);
      expect(categorizer.categoryOf(room), ChatCategory.personal);
    });

    test('follows a correction', () async {
      final room = sms('55504', 'FLASH SALE! 40% off today only.');
      await counts.ready(room);
      await room.setChatCategoryCorrection(ChatCategory.junk);
      expect(categorizer.categoryOf(room), ChatCategory.junk);
    });

    test('is Personal with its category switched off', () async {
      final room = sms('55504', 'FLASH SALE! 40% off today only.');
      await counts.ready(room);
      await ChatCategorySettings.setCategory(
        client,
        ChatCategory.offers,
        false,
      );
      expect(categorizer.categoryOf(room), ChatCategory.personal);
    });

    test('reads a code from the newest message', () async {
      final room = sms('55501', 'Your Quillfield Bank code is 482913.');
      await counts.ready(room);
      expect(categorizer.categoryOf(room), ChatCategory.codes);
    });
  });
}
