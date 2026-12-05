// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/utils/notification_body.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:matrix/matrix.dart';

import 'message_search/search_test_client.dart';

void main() {
  late Room room;
  late L10n l10n;

  setUpAll(() async {
    final client = await createSearchTestClient();
    room = client.getRoomById('!726s6s6q:example.com')!;
    l10n = await L10n.delegate.load(const Locale('en'));
  });

  Event event(
    Map<String, Object?> content, {
    String sender = '@gmessages_15551234567:example.com',
    String type = EventTypes.Message,
  }) => Event(
    content: content,
    type: type,
    eventId: r'$e',
    senderId: sender,
    originServerTs: DateTime.fromMillisecondsSinceEpoch(1000),
    room: room,
  );

  test('a mention sent as "@[Name]" notifies as "@Name"', () {
    expect(
      notificationBodyOf(
        event({
          'msgtype': MessageTypes.Text,
          'body': '@[Drew Andersen] see this',
          'format': 'org.matrix.custom.html',
          'formatted_body':
              '<a href="https://matrix.to/#/@imessage_drew:example.com">'
              '@[Drew Andersen]</a> see this',
        }),
        l10n,
      ),
      '@Drew Andersen see this',
    );
  });

  test('a bridge placeholder notifies as the photo it stands for', () {
    expect(
      notificationBodyOf(
        event({
          'msgtype': MessageTypes.Notice,
          'body': 'Waiting for attachment PXL_1.jpg',
          'fi.mau.gmessages.media_pending': true,
        }),
        l10n,
      ),
      'Photo',
    );
  });

  test('a bridge placeholder for a video notifies as Video', () {
    expect(
      notificationBodyOf(
        event({
          'msgtype': MessageTypes.Notice,
          'body': 'Waiting for attachment PXL_2.mp4',
          'fi.mau.gmessages.media_pending': true,
        }),
        l10n,
      ),
      'Video',
    );
  });

  test('a failed transfer, also when it is an edit, says so', () {
    expect(
      notificationBodyOf(
        event({
          'msgtype': MessageTypes.Notice,
          'body': 'Failed to transfer attachment PXL_3.jpg',
        }),
        l10n,
      ),
      "Photo didn't arrive",
    );
    expect(
      notificationBodyOf(
        event({
          'msgtype': MessageTypes.Notice,
          'body': '* Failed to transfer attachment PXL_3.jpg',
          'm.new_content': {
            'msgtype': MessageTypes.Notice,
            'body': 'Failed to transfer attachment PXL_3.jpg',
          },
          'm.relates_to': {'rel_type': 'm.replace', 'event_id': r'$p'},
        }),
        l10n,
      ),
      "Photo didn't arrive",
    );
  });

  test('the same notice from anyone else is its text', () {
    expect(
      notificationBodyOf(
        event({
          'msgtype': MessageTypes.Notice,
          'body': 'Waiting for attachment PXL_1.jpg',
        }, sender: '@whatsappbot:example.com'),
        l10n,
      ),
      'Waiting for attachment PXL_1.jpg',
    );
  });
  test('a bridge placeholder does not make its sender a bot', () {
    expect(
      notificationSenderIsBot(
        event({
          'msgtype': MessageTypes.Notice,
          'body': 'Waiting for attachment PXL_1.jpg',
          'fi.mau.gmessages.media_pending': true,
        }),
      ),
      isFalse,
    );
    expect(
      notificationSenderIsBot(
        event({
          'msgtype': MessageTypes.Notice,
          'body': 'Failed to transfer attachment PXL_1.jpg',
        }),
      ),
      isFalse,
    );
  });

  test('any other notice still comes from a bot', () {
    expect(
      notificationSenderIsBot(
        event({
          'msgtype': MessageTypes.Notice,
          'body': 'Your verification code is 123456',
        }, sender: '@whatsappbot:example.com'),
      ),
      isTrue,
    );
    expect(
      notificationSenderIsBot(
        event({'msgtype': MessageTypes.Text, 'body': 'hi'}),
      ),
      isFalse,
    );
  });

  group('media says what it is, never who sent it', () {
    final photo = {
      'msgtype': MessageTypes.Image,
      'body': 'PXL_1.jpg',
      'url': 'mxc://example.com/photo',
      'info': {'mimetype': 'image/jpeg'},
    };
    final cases = <String, (Map<String, Object?>, String, String)>{
      'a photo': (photo, EventTypes.Message, '🖼️ Photo'),
      'a photo with a caption': (
        {...photo, 'body': 'Look at this', 'filename': 'PXL_1.jpg'},
        EventTypes.Message,
        '🖼️ Look at this',
      ),
      'a GIF': (
        {
          ...photo,
          'body': 'wave.gif',
          'info': {'mimetype': 'image/gif'},
        },
        EventTypes.Message,
        'GIF',
      ),
      'a video': (
        {
          'msgtype': MessageTypes.Video,
          'body': 'clip.mp4',
          'url': 'mxc://example.com/clip',
          'info': {'mimetype': 'video/mp4', 'duration': 9000},
        },
        EventTypes.Message,
        '🎥 Video',
      ),
      'a voice message': (
        {
          'msgtype': MessageTypes.Audio,
          'body': 'Voice message.ogg',
          'url': 'mxc://example.com/voice',
          'info': {'mimetype': 'audio/ogg', 'duration': 4000},
          'org.matrix.msc3245.voice': <String, Object?>{},
        },
        EventTypes.Message,
        '🎤 Voice message',
      ),
      'an audio file': (
        {
          'msgtype': MessageTypes.Audio,
          'body': 'song.mp3',
          'url': 'mxc://example.com/song',
          'info': {'mimetype': 'audio/mpeg'},
        },
        EventTypes.Message,
        '🎵 Audio',
      ),
      'a file': (
        {
          'msgtype': MessageTypes.File,
          'body': 'report.pdf',
          'url': 'mxc://example.com/report',
        },
        EventTypes.Message,
        '📎 report.pdf',
      ),
      'a file with a caption': (
        {
          'msgtype': MessageTypes.File,
          'body': 'Q3 numbers',
          'filename': 'report.pdf',
          'url': 'mxc://example.com/report',
        },
        EventTypes.Message,
        '📎 Q3 numbers',
      ),
      'a sticker': (
        {'body': 'Waving', 'url': 'mxc://example.com/sticker', 'info': {}},
        EventTypes.Sticker,
        'Sticker',
      ),
      'a location': (
        {
          'msgtype': MessageTypes.Location,
          'body': 'Location',
          'geo_uri': 'geo:52.5,13.4',
        },
        EventTypes.Message,
        '📍 Location',
      ),
    };
    for (final MapEntry(key: name, value: (content, type, text))
        in cases.entries) {
      test(name, () {
        expect(notificationBodyOf(event(content, type: type), l10n), text);
      });
    }

    test('a photo that comes as the edit of a placeholder', () {
      expect(
        notificationBodyOf(
          event({
            'msgtype': MessageTypes.Notice,
            'body': '* Waiting for attachment PXL_1.jpg',
            'm.new_content': photo,
            'm.relates_to': {
              'rel_type': RelationshipTypes.edit,
              'event_id': r'$p',
            },
          }),
          l10n,
        ),
        '🖼️ Photo',
      );
    });

    test('a desktop toast names the sender in a group only', () {
      expect(
        notificationToastBody(event(photo), l10n, sender: 'Payton Adams'),
        'Payton Adams: 🖼️ Photo',
      );
      expect(notificationToastBody(event(photo), l10n), '🖼️ Photo');
    });
  });
}
