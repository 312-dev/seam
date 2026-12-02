// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pages/chat_list/message_preview_cache.dart';
import 'package:fluffychat/utils/composer_mentions.dart';
import 'package:fluffychat/utils/matrix_sdk_extensions/matrix_locals.dart';
import 'package:fluffychat/utils/mention_brackets.dart';
import 'package:fluffychat/utils/message_effects.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:matrix/matrix.dart';

import '../pages/chat_list/chat_list_fakes.dart';

/// A mention the composer writes as "@[Name]" goes out as "@Name", in the
/// body the bridges send on and in the mention's link, and shows that way
/// wherever a message is shown as plain text.
void main() {
  late FakeChatListClient client;
  late Room room;
  const drew = '@imessage_drew:x';

  setUp(() async {
    client = await setUpFakeChatList('mention brackets');
    room = addFakeChat(client, '!squad:x', 'Squad Goals');
    for (final (id, name) in [
      (drew, 'Drew Andersen'),
      ('@imessage_mia:x', 'Mia Chen'),
      (client.userID!, 'Gray'),
    ]) {
      room.setState(
        StrippedStateEvent(
          type: EventTypes.RoomMember,
          content: {'membership': 'join', 'displayname': name},
          senderId: id,
          stateKey: id,
        ),
      );
    }
  });

  tearDown(() => tearDownFakeChatList(client));

  group('a message mentioning someone as "@[Name]"', () {
    late Map<String, Object?> content;
    setUp(
      () => content = room.textContentWithMentions('@[Drew Andersen] see this'),
    );

    test('says "@Name" in its body', () {
      expect(content['body'], '@Drew Andersen see this');
    });

    test('links the mention to them, with their name alone as its text', () {
      expect(
        content['formatted_body'],
        '<a href="https://matrix.to/#/$drew">Drew Andersen</a> see this',
      );
    });

    test('lists them in m.mentions', () {
      expect(content['m.mentions'], {
        'user_ids': [drew],
      });
    });
  });

  group('a mention picked in the composer, shortened to "Drew"', () {
    late Map<String, Object?> content;
    setUp(
      () => content = room.textContentWithMentions(
        'Drew see this',
        mentions: const [ComposerMention(0, 4, drew)],
      ),
    );

    test('says "@Drew" in its body', () {
      expect(content['body'], '@Drew see this');
    });

    test('links "Drew" to the user it was picked for', () {
      expect(
        content['formatted_body'],
        '<a href="https://matrix.to/#/$drew">Drew</a> see this',
      );
    });

    test('lists them in m.mentions', () {
      expect(content['m.mentions'], {
        'user_ids': [drew],
      });
    });
  });

  test('a picked mention keeps the Markdown around it', () {
    final content = room.textContentWithMentions(
      'Drew, **look** at this',
      mentions: const [ComposerMention(0, 4, drew)],
    );
    expect(content['body'], '@Drew, **look** at this');
    expect(
      content['formatted_body'],
      '<a href="https://matrix.to/#/$drew">Drew</a>, <strong>look</strong> at this',
    );
  });

  test('a caption mentions them too', () {
    final caption = room.formattedContent(
      'Drew see this',
      mentions: const [ComposerMention(0, 4, drew)],
    );
    expect(caption['m.mentions'], {
      'user_ids': [drew],
    });
  });

  test('a message with an effect mentions them too', () {
    final content = room.textContentWithEffect(
      '@[Drew Andersen] see this',
      MessageEffect.values.first,
    );
    expect(content['m.mentions'], {
      'user_ids': [drew],
    });
  });

  test('"@[Name]" that names no member stays as written', () {
    final content = room.textContentWithMentions('@[Nobody Here] see this');
    expect(content['body'], '@[Nobody Here] see this');
    expect(content.containsKey('formatted_body'), isFalse);
    expect(content.containsKey('m.mentions'), isFalse);
  });

  group('shown as plain text', () {
    Event event(Map<String, Object?> content) => Event(
      content: content,
      type: EventTypes.Message,
      eventId: r'$e',
      senderId: client.userID!,
      originServerTs: DateTime(2026, 12, 1),
      room: room,
    );

    test('a message that mentions them reads "@Name"', () {
      final sent = event({
        'msgtype': 'm.text',
        'body': '@[Drew Andersen] see this',
        'format': 'org.matrix.custom.html',
        'formatted_body':
            '<a href="https://matrix.to/#/$drew">@[Drew Andersen]</a> see this',
      });
      expect(
        withPlainMentions(sent, '@[Drew Andersen] see this'),
        '@Drew Andersen see this',
      );
    });

    test('the chat list previews it as "@Name"', () async {
      final l10n = await L10n.delegate.load(const Locale('en'));
      final sent = event({
        'msgtype': 'm.text',
        'body': '@[Drew Andersen] see this',
        'format': 'org.matrix.custom.html',
        'formatted_body':
            '<a href="https://matrix.to/#/$drew">@[Drew Andersen]</a> see this',
      });
      expect(
        MessagePreviewCache.preview(sent, l10n, MatrixLocals(l10n)).text,
        '@Drew Andersen see this',
      );
    });

    test('"@[Name]" in a message that mentions no one stays', () {
      final plain = event({
        'msgtype': 'm.text',
        'body': '@[Drew Andersen] see this',
      });
      expect(
        withPlainMentions(plain, '@[Drew Andersen] see this'),
        '@[Drew Andersen] see this',
      );
    });
  });
}
