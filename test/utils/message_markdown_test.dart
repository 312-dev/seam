// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

// ignore_for_file: implementation_imports

import 'package:fluffychat/utils/mention_brackets.dart';
import 'package:fluffychat/utils/message_markdown.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:matrix/matrix.dart';
import 'package:matrix/src/utils/markdown.dart' as sdk;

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

void main() {
  final noCode = isNot(anyOf(contains('<pre'), contains('<code')));

  group('messageMarkdown', () {
    // Everything the SDK formats that holds no line it would make an
    // indented code block, among it lines indented inside a list, a fenced
    // block and a paragraph.
    const formattedAlike = [
      'See you there',
      '**bold** and _italic_ and ~~struck~~',
      '||a spoiler|| and `inline code`',
      '> a quote\n> on two lines',
      '- one\n- two',
      '1. one\n2. two',
      '- one\n    - nested four spaces in',
      '- one\n\n    still item one',
      '```\nfinal x = 1;\n    indented in the fence\n```',
      '# A heading',
      'one line\nand the next',
      'one\n\n\n\nand three blank lines on',
      '| a | b |\n|---|---|\n| 1 | 2 |',
      'https://example.com and <b>not a tag</b>',
      r'$x^2$ and @room',
      'A paragraph\n    with an indented line after it',
      '  two spaces in',
    ];
    for (final text in formattedAlike) {
      test('formats ${text.split('\n').first} as the SDK does', () {
        expect(messageMarkdown(text), sdk.markdown(text));
      });
    }

    for (final (name, text) in [
      ('four spaces', '    So here is the plan'),
      ('a tab', '\tSo here is the plan'),
      (
        'four spaces after a first paragraph',
        'Okay\n\n    So here is the plan',
      ),
    ]) {
      test('keeps a paragraph indented by $name as text', () {
        final html = messageMarkdown(text);
        expect(html, noCode);
        // Indented as typed, a tab to the next multiple of four.
        expect(html, contains('&nbsp;&nbsp;&nbsp;&nbsp;So here is the plan'));
        // The SDK makes it code.
        expect(sdk.markdown(text), contains('<pre><code>'));
      });
    }
  });

  group('the "send" and "me" commands', () {
    late _SendingClient client;
    late Room room;

    setUp(() async {
      client = await setUpFakeChatList(
        'message markdown commands',
        create: (name, database) => _SendingClient(name, database: database),
      );
      useAppTextCommands(client);
      room = addFakeChat(client, '!squad:x', 'Squad Goals');
    });

    tearDown(() => tearDownFakeChatList(client));

    test('send an indented message as text', () async {
      await room.sendTextEvent('    So here is the plan');
      final content = client.sent.last;
      expect(content['msgtype'], MessageTypes.Text);
      expect(content['body'], '    So here is the plan');
      expect(content['formatted_body'] ?? '', noCode);
    });

    test('send an indented emote as text', () async {
      await room.sendTextWithMentions('/me     waves');
      final content = client.sent.last;
      expect(content['msgtype'], MessageTypes.Emote);
      expect(content['body'], '    waves');
      expect(content['formatted_body'] ?? '', noCode);
    });

    test('send a plain emote as before', () async {
      await room.sendTextWithMentions('/me waves');
      final content = client.sent.last;
      expect(content['msgtype'], MessageTypes.Emote);
      expect(content['body'], 'waves');
      expect(content.containsKey('formatted_body'), isFalse);
    });
  });
}
