// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

@TestOn('vm')
library;

import 'dart:convert';

import 'package:fluffychat/utils/media_browser/media_backend.dart';
import 'package:fluffychat/utils/media_browser/media_classifier.dart';
import 'package:fluffychat/utils/media_browser/room_media_index.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:matrix/matrix.dart' hide MediaKind;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

const _room = '!room:example.org';

MatrixEvent _matrixEvent(
  String id,
  int ts, {
  String type = 'm.room.message',
  Map<String, Object?>? content,
  Map<String, Object?>? unsigned,
}) => MatrixEvent(
  type: type,
  eventId: id,
  roomId: _room,
  senderId: '@a:x',
  originServerTs: DateTime.fromMillisecondsSinceEpoch(ts),
  content:
      content ??
      {'msgtype': 'm.image', 'body': '$id.jpg', 'url': 'mxc://x/$id'},
  unsigned: unsigned,
);

List<String> _ids(List<RawMediaEvent> events) => [
  for (final event in events) event.eventId,
];

void main() {
  group('mediaEventFilter', () {
    test('asks for attachments by the url flag', () {
      expect(jsonDecode(mediaEventFilter(MediaEventStream.attachments)), {
        'types': ['m.room.message'],
        'contains_url': true,
      });
    });

    test('asks for text as messages without a url', () {
      expect(jsonDecode(mediaEventFilter(MediaEventStream.text)), {
        'types': ['m.room.message'],
        'contains_url': false,
      });
    });

    test('asks an encrypted room for every message', () {
      expect(jsonDecode(mediaEventFilter(MediaEventStream.all)), {
        'types': ['m.room.message', 'm.room.encrypted'],
      });
    });
  });

  group('ServerMediaPager', () {
    test('sends the room, direction, token, limit and filter', () async {
      late List<Object?> sent;
      final pager = ServerMediaPager(_room, (
        roomId,
        dir, {
        from,
        to,
        limit,
        filter,
      }) async {
        sent = [roomId, dir, from, to, limit, filter];
        return GetRoomEventsResponse(
          chunk: [_matrixEvent(r'$a', 2), _matrixEvent(r'$b', 1)],
          start: 't0',
          end: 't1',
        );
      });
      final page = await pager.page(
        MediaEventStream.attachments,
        from: 't0',
        limit: 100,
      );
      expect(sent, [
        _room,
        Direction.b,
        't0',
        null,
        100,
        mediaEventFilter(MediaEventStream.attachments),
      ]);
      expect(_ids(page.events), [r'$a', r'$b']);
      expect(page.events.first.timestamp, 2);
      expect(page.next, 't1');
    });

    test('decrypts, and leaves out what is deleted or unreadable', () async {
      final pager = ServerMediaPager(
        _room,
        (roomId, dir, {from, to, limit, filter}) async => GetRoomEventsResponse(
          chunk: [
            _matrixEvent(r'$enc', 5, type: 'm.room.encrypted', content: {}),
            _matrixEvent(r'$nokey', 4, type: 'm.room.encrypted', content: {}),
            _matrixEvent(r'$gone', 3, unsigned: {'redacted_because': {}}),
            _matrixEvent(r'$plain', 2),
          ],
          start: 't0',
        ),
        decrypt: (event) async =>
            event.eventId == r'$enc' ? _matrixEvent(event.eventId, 5) : event,
      );
      final page = await pager.page(MediaEventStream.all, limit: 10);
      expect(_ids(page.events), [r'$enc', r'$plain']);
      expect(page.next, isNull);
    });
  });

  group('LocalMediaStore', () {
    late Database database;
    late LocalMediaStore store;

    setUp(() async {
      sqfliteFfiInit();
      database = await databaseFactoryFfi.openDatabase(inMemoryDatabasePath);
      // The table as the SDK's BoxCollection creates it.
      await database.execute(
        'CREATE TABLE box_events (k TEXT PRIMARY KEY NOT NULL, v TEXT)',
      );
      store = LocalMediaStore(database);
    });

    tearDown(() => database.close());

    Future<void> put(
      String id,
      int ts, {
      String room = _room,
      String type = 'm.room.message',
      Map<String, Object?>? content,
      Map<String, Object?>? unsigned,
      int status = 2,
    }) => database.insert('box_events', {
      'k': '$room|$id',
      'v': jsonEncode({
        'type': type,
        'event_id': id,
        'room_id': room,
        'sender': '@a:x',
        'origin_server_ts': ts,
        'content':
            content ??
            {'msgtype': 'm.image', 'body': '$id.jpg', 'url': 'mxc://x/$id'},
        'unsigned': ?unsigned,
        'status': status,
      }),
    });

    Map<String, Object?> text(String body) => {
      'msgtype': 'm.text',
      'body': body,
    };

    test('returns the attachments of the room, newest first', () async {
      await put('old', 1);
      await put('new', 3);
      await put(
        'encrypted',
        2,
        content: {
          'msgtype': 'm.video',
          'body': 'v.mp4',
          'file': {'url': 'mxc://x/enc'},
        },
      );
      await put('text', 4, content: text('see https://a.example'));
      await put('state', 5, type: 'm.room.topic', content: {'topic': 'x'});
      await put('elsewhere', 6, room: '!other:example.org');
      // A room whose ID starts with this room's ID is another room.
      await put('prefix', 7, room: '$_room.evil');

      final events = await store.page(
        _room,
        MediaEventStream.attachments,
        limit: 10,
      );
      expect(_ids(events), ['new', 'encrypted', 'old']);
      expect(events.first.content['url'], 'mxc://x/new');
      expect(events.first.senderId, '@a:x');
      expect(events.first.timestamp, 3);
    });

    test('returns text with a link and locations, and no other text', () async {
      await put('link', 3, content: text('see https://a.example'));
      await put('plain', 2, content: text('nothing here'));
      await put(
        'place',
        1,
        content: {
          'msgtype': 'm.location',
          'body': 'Park',
          'geo_uri': 'geo:1,2',
        },
      );
      await put('image', 4);
      expect(_ids(await store.page(_room, MediaEventStream.text, limit: 10)), [
        'link',
        'place',
      ]);
      expect(_ids(await store.page(_room, MediaEventStream.all, limit: 10)), [
        'image',
        'link',
        'place',
      ]);
    });

    test('leaves out deleted messages and ones still being sent', () async {
      await put('kept', 3);
      await put(
        'deleted',
        2,
        unsigned: {
          'redacted_because': {'type': 'x'},
        },
      );
      await put('sending', 4, status: 0);
      await put('failed', 5, status: -1);
      expect(
        _ids(await store.page(_room, MediaEventStream.attachments, limit: 10)),
        ['kept'],
      );
    });

    test('pages by the last event of the page before', () async {
      for (var i = 1; i <= 7; i++) {
        // 3 and 4 were sent in the same millisecond.
        await put('e$i', i == 4 ? 3 : i);
      }
      final seen = <String>[];
      RawMediaEvent? last;
      while (true) {
        final page = await store.page(
          _room,
          MediaEventStream.attachments,
          beforeTimestamp: last?.timestamp,
          beforeEventId: last?.eventId,
          limit: 3,
        );
        seen.addAll(_ids(page));
        if (page.length < 3) break;
        last = page.last;
      }
      expect(seen, ['e7', 'e6', 'e5', 'e4', 'e3', 'e2', 'e1']);
    });

    test('searches text, file names and preview titles', () async {
      await put(
        'photo',
        5,
        content: {
          'msgtype': 'm.image',
          'body': 'Sunset at the lake',
          'filename': 'IMG_0042.jpg',
          'url': 'mxc://x/p',
        },
      );
      await put(
        'link',
        4,
        content: {
          'msgtype': 'm.text',
          'body': 'https://dac.gen.xyz',
          'com.beeper.linkpreviews': [
            {'matched_url': 'https://dac.gen.xyz', 'og:title': 'My Account'},
          ],
        },
      );
      await put('chatter', 3, content: text('sunset was great'));
      Future<List<String>> find(List<String> words) async =>
          _ids(await store.search(_room, words, limit: 10));

      expect(await find(['sunset']), ['photo']);
      expect(await find(['img_0042']), ['photo']);
      expect(await find(['account']), ['link']);
      expect(await find(['sunset', 'lake']), ['photo']);
      expect(await find(['sunset', 'account']), isEmpty);
      // A wildcard in the query is text, not a pattern.
      expect(await find(['%']), isEmpty);
      expect(await find(['img_']), ['photo']);
      expect(await find(['imgx0042']), isEmpty);
    });
  });
}
