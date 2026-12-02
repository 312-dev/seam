// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:fluffychat/utils/forward_content.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('a forwarded reply in a thread loses its relation', () {
    final content = <String, Object?>{
      'msgtype': 'm.text',
      'body': 'hello',
      'm.relates_to': {
        'rel_type': 'm.thread',
        'event_id': r'$root',
        'm.in_reply_to': {'event_id': r'$parent'},
      },
    };

    final forwarded = forwardableContent(content);

    expect(forwarded, {'msgtype': 'm.text', 'body': 'hello'});
    // The message shown in the chat keeps its relation.
    expect(content, contains('m.relates_to'));
  });

  test('a media message keeps everything but its relation', () {
    final content = <String, Object?>{
      'msgtype': 'm.image',
      'body': 'photo.jpg',
      'url': 'mxc://example.org/abc',
      'info': {'mimetype': 'image/jpeg', 'size': 1234},
      'm.relates_to': {
        'm.in_reply_to': {'event_id': r'$parent'},
      },
    };

    expect(forwardableContent(content), {
      'msgtype': 'm.image',
      'body': 'photo.jpg',
      'url': 'mxc://example.org/abc',
      'info': {'mimetype': 'image/jpeg', 'size': 1234},
    });
  });
}
