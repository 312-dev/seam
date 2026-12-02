// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:fluffychat/utils/composer_mentions.dart';
import 'package:fluffychat/utils/mention_brackets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:matrix/matrix.dart';

import '../pages/chat_list/chat_list_fakes.dart';

/// A server that takes every message sent and keeps what it was sent.
class _SendingClient extends FakeChatListClient {
  _SendingClient(super.clientName, {required super.database});

  final sent = <Map<String, Object?>>[];

  @override
  Future<String> sendMessage(
    String roomId,
    String eventType,
    String txnId,
    Map<String, Object?> body,
  ) async {
    sent.add(body);
    return '\$sent-$txnId';
  }
}

/// A line indented by four spaces or a tab is text, not an indented code
/// block: people texting never mean code by indenting. The message keeps
/// its text, spaces and all, and a fenced block is still code.
void main() {
  late _SendingClient client;
  late Room room;
  const drew = '@imessage_drew:x';

  setUp(() async {
    client = await setUpFakeChatList(
      'no indented code',
      create: (name, database) => _SendingClient(name, database: database),
    );
    room = addFakeChat(client, '!squad:x', 'Squad Goals');
    for (final (id, name) in [
      (drew, 'Drew Andersen'),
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

  /// What went out for [text], sent as the composer sends it.
  Future<Map<String, Object?>> send(
    String text, {
    List<ComposerMention> mentions = const [],
    String? editEventId,
    Event? inReplyTo,
    bool parseCommands = true,
  }) async {
    await room.sendTextWithMentions(
      text,
      mentions: mentions,
      editEventId: editEventId,
      inReplyTo: inReplyTo,
      parseCommands: parseCommands,
    );
    return client.sent.last;
  }

  final noCode = isNot(anyOf(contains('<pre'), contains('<code')));

  for (final (name, text) in [
    ('four spaces', '    So here is the plan'),
    ('a tab', '\tSo here is the plan'),
    ('four spaces after a first paragraph', 'Okay\n\n    So here is the plan'),
    ('four spaces on two lines', '    So here is\n    the plan'),
  ]) {
    test(
      'a paragraph indented by $name is not code and keeps its text',
      () async {
        final content = await send(text);
        expect(content['body'], text);
        expect(content['formatted_body'] ?? '', noCode);
      },
    );
  }

  test('an indented message with nothing else to format is sent as its '
      'text alone', () async {
    final content = await send('    So here is the plan');
    expect(content['body'], '    So here is the plan');
    expect(content.containsKey('formatted_body'), isFalse);
  });

  test('a tab keeps its indentation in the formatted text', () async {
    final content = await send('\tSo here is the plan');
    expect(content['body'], '\tSo here is the plan');
    expect(
      content['formatted_body'],
      '&nbsp;&nbsp;&nbsp;&nbsp;So here is the plan',
    );
  });

  test('sent without parsing commands too', () async {
    final content = await send('    So here is the plan', parseCommands: false);
    expect(content['body'], '    So here is the plan');
    expect(content['formatted_body'] ?? '', noCode);
  });

  test('a fenced block is still code', () async {
    final content = await send('```\nfinal x = 1;\n```');
    expect(content['formatted_body'], contains('<pre><code'));
    expect(content['formatted_body'], contains('final x = 1;'));
  });

  test('Markdown around an indented line still formats', () async {
    final content = await send('    So **here** is the plan');
    expect(content['body'], '    So **here** is the plan');
    expect(
      content['formatted_body'],
      '&nbsp;&nbsp;&nbsp;&nbsp;So <strong>here</strong> is the plan',
    );
    expect(content['formatted_body'], noCode);
  });

  test('a picked mention in an indented line links to them', () async {
    // The composer holds a picked mention as the name alone, bound to its
    // member, and sends it as "@Name".
    const text = '    So Drew is coming';
    final start = text.indexOf('Drew');
    final content = await send(
      text,
      mentions: [ComposerMention(start, start + 4, drew)],
    );
    expect(content['body'], '    So @Drew is coming');
    expect(
      content['formatted_body'],
      contains('<a href="https://matrix.to/#/$drew">Drew</a>'),
    );
    expect(content['formatted_body'], noCode);
    expect(content['m.mentions'], {
      'user_ids': [drew],
    });
  });

  test('an edit to an indented line is not code', () async {
    final content = await send('    So here is the plan', editEventId: r'$old');
    final newContent = content['m.new_content']! as Map<String, Object?>;
    expect(newContent['body'], '    So here is the plan');
    expect(newContent['formatted_body'] ?? '', noCode);
    expect(content['formatted_body'] ?? '', noCode);
    expect(
      (content['m.relates_to']! as Map)['rel_type'],
      RelationshipTypes.edit,
    );
  });

  test('a reply that starts indented is not code', () async {
    final original = Event(
      content: {'msgtype': 'm.text', 'body': 'What is the plan?'},
      type: EventTypes.Message,
      eventId: r'$question',
      senderId: drew,
      originServerTs: DateTime(2026, 12, 2),
      room: room,
    );
    final content = await send('    So here is the plan', inReplyTo: original);
    // After the quote of the message it answers, which the SDK puts first.
    expect(content['body'], endsWith('\n\n    So here is the plan'));
    expect(content['formatted_body'] ?? '', noCode);
    expect(
      ((content['m.relates_to']! as Map)['m.in_reply_to']! as Map)['event_id'],
      original.eventId,
    );
  });

  test('a plain message is sent as plain text', () async {
    final content = await send('See you there');
    expect(content['body'], 'See you there');
    expect(content.containsKey('formatted_body'), isFalse);
  });
}
