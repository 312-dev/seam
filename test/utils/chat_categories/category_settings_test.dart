// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:convert';

import 'package:fluffychat/utils/chat_categories/category_rules.dart';
import 'package:fluffychat/utils/chat_categories/category_settings.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:matrix/matrix.dart';

import '../../pages/chat_list/chat_list_fakes.dart';

void main() {
  late FakeChatListClient client;
  late FakeChatListRoom room;

  setUp(() async {
    client = await setUpFakeChatList('chat category settings test');
    room = addFakeChat(client, '!shop:x', '55504', partner: '@gm_55504:x');
  });

  tearDown(() => tearDownFakeChatList(client));

  void store(Map<String, Object?> content) {
    client.accountData[ChatCategorySettings.accountDataType] = BasicEvent(
      type: ChatCategorySettings.accountDataType,
      content: content,
    );
  }

  Map<String, Object?> stored() =>
      client.accountData[ChatCategorySettings.accountDataType]!.content;

  group('switches', () {
    test('are all on with nothing stored', () {
      final settings = ChatCategorySettings.of(client);
      expect(settings.enabled, isTrue);
      for (final category in ChatCategory.values) {
        expect(settings.isOn(category), isTrue, reason: category.name);
      }
    });

    test('the master switch turns every category off', () {
      store({'version': 1, 'enabled': false});
      final settings = ChatCategorySettings.of(client);
      expect(settings.enabled, isFalse);
      expect(settings.isOn(ChatCategory.updates), isFalse);
      expect(settings.isOn(ChatCategory.junk), isFalse);
    });

    test('a category switched off is off and the rest stay on', () {
      store({
        'version': 1,
        'enabled': true,
        'categories': {'offers': false},
      });
      final settings = ChatCategorySettings.of(client);
      expect(settings.isOn(ChatCategory.offers), isFalse);
      expect(settings.isOn(ChatCategory.updates), isTrue);
      expect(settings.isOn(ChatCategory.codes), isTrue);
    });

    test('a value that is not a boolean counts as on', () {
      store({
        'enabled': 'no',
        'categories': {'offers': 0},
      });
      final settings = ChatCategorySettings.of(client);
      expect(settings.enabled, isTrue);
      expect(settings.isOn(ChatCategory.offers), isTrue);
    });

    test('a write keeps what this version does not know', () async {
      store({
        'version': 2,
        'enabled': true,
        'categories': {'offers': false, 'travel': true},
        'sort_order': 'newest',
      });
      await ChatCategorySettings.setCategory(client, ChatCategory.codes, false);
      final content = stored();
      expect(content['version'], 2);
      expect(content['sort_order'], 'newest');
      expect(content['categories'], {
        'offers': false,
        'travel': true,
        'codes': false,
      });
      expect(content['updated_at'], isA<int>());
    });

    test('the first write stores version 1', () async {
      await ChatCategorySettings.setEnabled(client, false);
      expect(stored()['version'], 1);
      expect(stored()['enabled'], isFalse);
      expect(ChatCategorySettings.of(client).enabled, isFalse);
    });

    test('a write turns a category back on', () async {
      store({
        'version': 1,
        'categories': {'junk': false},
      });
      await ChatCategorySettings.setCategory(client, ChatCategory.junk, true);
      expect(ChatCategorySettings.of(client).isOn(ChatCategory.junk), isTrue);
    });
  });

  group('a correction', () {
    test('is absent at first', () {
      expect(room.chatCategoryCorrection, isNull);
    });

    test('is private room account data naming the category', () async {
      await room.setChatCategoryCorrection(ChatCategory.updates);
      expect(client.roomAccountDataWrites, hasLength(1));
      final [roomId, type, json] = client.roomAccountDataWrites.single.split(
        ' ',
      );
      expect(roomId, '!shop:x');
      expect(type, ChatCategorySettings.correctionType);
      final content = jsonDecode(json) as Map<String, Object?>;
      expect(content['version'], 1);
      expect(content['category'], 'updates');
      expect(content['set_at'], isA<int>());
      expect(room.chatCategoryCorrection, ChatCategory.updates);
    });

    test(
      'to Personal is kept, as it keeps a chat out of every category',
      () async {
        await room.setChatCategoryCorrection(ChatCategory.personal);
        expect(room.chatCategoryCorrection, ChatCategory.personal);
      },
    );

    test('is cleared with an empty event', () async {
      await room.setChatCategoryCorrection(ChatCategory.offers);
      await room.setChatCategoryCorrection(null);
      expect(
        client.roomAccountDataWrites.last,
        '!shop:x ${ChatCategorySettings.correctionType} {}',
      );
      expect(room.chatCategoryCorrection, isNull);
    });

    test('naming a category this version does not know is ignored', () {
      room.roomAccountData[ChatCategorySettings.correctionType] = BasicEvent(
        type: ChatCategorySettings.correctionType,
        content: {'version': 3, 'category': 'travel'},
      );
      expect(room.chatCategoryCorrection, isNull);
    });
  });

  group('the category a chat is listed in', () {
    const on = ChatCategorySettings(enabled: true, off: {});

    test('is the rules\' when nothing else applies', () {
      expect(
        on.listedCategory(ChatCategory.offers, correction: null),
        ChatCategory.offers,
      );
    });

    test('is the correction over the rules\'', () {
      expect(
        on.listedCategory(ChatCategory.offers, correction: ChatCategory.junk),
        ChatCategory.junk,
      );
      expect(
        on.listedCategory(
          ChatCategory.codes,
          correction: ChatCategory.personal,
        ),
        ChatCategory.personal,
      );
    });

    test('is Personal when its category is off', () {
      const offersOff = ChatCategorySettings(
        enabled: true,
        off: {ChatCategory.offers},
      );
      expect(
        offersOff.listedCategory(ChatCategory.offers, correction: null),
        ChatCategory.personal,
      );
      expect(
        offersOff.listedCategory(
          ChatCategory.updates,
          correction: ChatCategory.offers,
        ),
        ChatCategory.personal,
      );
    });

    test('is Personal with categories off', () {
      const allOff = ChatCategorySettings(enabled: false, off: {});
      expect(
        allOff.listedCategory(ChatCategory.codes, correction: null),
        ChatCategory.personal,
      );
    });
  });
}
