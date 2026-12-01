// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:fluffychat/utils/media_browser/media_browser_source.dart';
import 'package:fluffychat/utils/media_browser/media_classifier.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fake_media_backend.dart';

RawMediaEvent _event(Map<String, Object?> content) => RawMediaEvent(
  eventId: r'$e',
  senderId: '@a:x',
  timestamp: 1700000000000,
  content: content,
);

List<MediaItem> _classify(Map<String, Object?> content) =>
    classifyMediaEvent(_event(content), roomId: '!r:x', networkId: 'imessage');

void main() {
  group('extractLinks', () {
    test('finds every link once, in order', () {
      expect(
        extractLinks(
          'see https://a.example/x and HTTP://b.example then '
          'https://a.example/x again',
        ),
        ['https://a.example/x', 'HTTP://b.example'],
      );
    });

    test('leaves out the punctuation after a link', () {
      expect(extractLinks('Is it https://a.example/x?'), [
        'https://a.example/x',
      ]);
      expect(extractLinks('(at https://a.example/x).'), [
        'https://a.example/x',
      ]);
    });

    test('keeps a bracket that closes one inside the link', () {
      expect(extractLinks('https://en.wikipedia.org/wiki/Mercury_(planet)'), [
        'https://en.wikipedia.org/wiki/Mercury_(planet)',
      ]);
    });

    test('ignores other schemes and text without a link', () {
      expect(extractLinks('mxc://x/abc and ftp://x and plain words'), isEmpty);
      expect(extractLinks('https:// nothing'), isEmpty);
    });

    test('gives the same result on the background isolate', () async {
      final bodies = [
        for (var i = 0; i < 4000; i++)
          'Message number $i, https://site$i.example/page ${'filler ' * 20}',
      ];
      expect(
        bodies.fold<int>(0, (sum, body) => sum + body.length),
        greaterThan(linkExtractionIsolateThreshold),
      );
      final links = await extractLinksOfAll(bodies);
      expect(links, hasLength(4000));
      expect(links[7], ['https://site7.example/page']);
    });
  });

  group('classifyMediaEvent', () {
    test('reads an image', () {
      final item = _classify({
        'msgtype': 'm.image',
        'body': 'IMG_1.jpg',
        'url': 'mxc://x/full',
        'info': {
          'w': 4032,
          'h': 3024,
          'size': 2500000,
          'mimetype': 'image/jpeg',
          'thumbnail_url': 'mxc://x/thumb',
        },
      }).single;
      expect(item.kind, MediaKind.image);
      expect(item.eventId, r'$e');
      expect(item.roomId, '!r:x');
      expect(item.networkId, 'imessage');
      expect(item.sentAt.millisecondsSinceEpoch, 1700000000000);
      expect(item.mxc, Uri.parse('mxc://x/full'));
      expect(item.thumbnailMxc, Uri.parse('mxc://x/thumb'));
      expect((item.width, item.height), (4032, 3024));
      expect(item.sizeBytes, 2500000);
      expect(item.mimeType, 'image/jpeg');
      expect(item.fileName, 'IMG_1.jpg');
      expect(item.caption, isNull);
      expect(item.encrypted, isFalse);
    });

    test('reads an encrypted video with its encrypted thumbnail', () {
      final item = _classify({
        'msgtype': 'm.video',
        'body': 'Look at the cat',
        'filename': 'cat.mp4',
        'file': {'url': 'mxc://x/enc', 'key': {}, 'iv': 'iv'},
        'info': {
          'duration': 13400,
          'thumbnail_file': {'url': 'mxc://x/encthumb', 'key': {}},
        },
      }).single;
      expect(item.kind, MediaKind.video);
      expect(item.encrypted, isTrue);
      expect(item.mxc, Uri.parse('mxc://x/enc'));
      expect(item.thumbnailMxc, Uri.parse('mxc://x/encthumb'));
      expect(item.duration, const Duration(milliseconds: 13400));
      expect(item.fileName, 'cat.mp4');
      expect(item.caption, 'Look at the cat');
    });

    test('reads audio, files and locations', () {
      expect(
        _classify({
          'msgtype': 'm.audio',
          'body': 'a.ogg',
          'url': 'mxc://x/a',
        }).single.kind,
        MediaKind.audio,
      );
      expect(
        _classify({
          'msgtype': 'm.file',
          'body': 'a.pdf',
          'url': 'mxc://x/a',
        }).single.kind,
        MediaKind.file,
      );
      final place = _classify({
        'msgtype': 'm.location',
        'body': 'Millennium Park',
        'geo_uri': 'geo:41.88,-87.62',
      }).single;
      expect(place.kind, MediaKind.location);
      expect(place.url, Uri.parse('geo:41.88,-87.62'));
      expect(place.title, 'Millennium Park');
    });

    test('lists one item per link, titled by the bridge preview', () {
      final items = _classify({
        'msgtype': 'm.text',
        'body': 'https://dac.gen.xyz/account and https://bloomroom.com',
        'com.beeper.linkpreviews': [
          {
            'matched_url': 'https://dac.gen.xyz/account',
            'og:title': 'My Account | .xyz',
            'og:image': 'mxc://x/preview',
          },
        ],
      });
      expect(items.map((item) => item.kind), everyElement(MediaKind.link));
      expect(items.map((item) => item.url.toString()), [
        'https://dac.gen.xyz/account',
        'https://bloomroom.com',
      ]);
      expect(items[0].title, 'My Account | .xyz');
      expect(items[0].thumbnailMxc, Uri.parse('mxc://x/preview'));
      expect(items[0].thumbnailIsIcon, isFalse);
      expect(items[1].title, isNull);
      expect(items[0].id, isNot(items[1].id));
      expect(items[0].caption, contains('and'));
    });

    test('marks a preview picture that is the site icon', () {
      final item = _classify({
        'msgtype': 'm.text',
        'body': 'https://metrp.io/i/a',
        'com.beeper.linkpreviews': [
          {
            'matched_url': 'https://metrp.io/i/a',
            'og:title': 'Metropolis',
            'og:image': 'mxc://x/favicon',
            'og:image:type': 'image/vnd.microsoft.icon',
            'matrix:image:size': 1150,
          },
        ],
      }).single;
      expect(item.thumbnailMxc, Uri.parse('mxc://x/favicon'));
      expect(item.thumbnailIsIcon, isTrue);
    });

    test('lists nothing for plain text, edits and broken attachments', () {
      expect(_classify({'msgtype': 'm.text', 'body': 'hello'}), isEmpty);
      expect(
        _classify({
          'msgtype': 'm.text',
          'body': '* https://a.example',
          'm.new_content': {'msgtype': 'm.text', 'body': 'https://a.example'},
          'm.relates_to': {'rel_type': 'm.replace', 'event_id': r'$o'},
        }),
        isEmpty,
      );
      expect(_classify({'msgtype': 'm.image', 'body': 'x.jpg'}), isEmpty);
      expect(
        _classify({'msgtype': 'm.image', 'body': 'x', 'url': 'https://x/y'}),
        isEmpty,
      );
      expect(_classify({}), isEmpty);
    });

    test('helpers build the events the other tests rely on', () {
      expect(
        classifyMediaEvent(imageEvent('a', 1), roomId: '!r:x').single.kind,
        MediaKind.image,
      );
      expect(
        classifyMediaEvent(videoEvent('a', 1), roomId: '!r:x').single.duration,
        const Duration(seconds: 8),
      );
    });
  });
}
