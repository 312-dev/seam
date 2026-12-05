// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

// Measures the media browser's data layer on a linked chat of three
// channels with 2,000 stored events between them, and prints the numbers
// docs/media-browser.md quotes. Run it with
//
//     flutter test test/perf/media_browser_bench_test.dart
//
// The expectations only check that the work was done. The times depend on
// the machine and are printed, not asserted.

// ignore_for_file: avoid_print

@TestOn('vm')
library;

import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:fluffychat/utils/media_browser/media_backend.dart';
import 'package:fluffychat/utils/media_browser/media_browser_source.dart';
import 'package:fluffychat/utils/media_browser/media_browser_sources.dart';
import 'package:fluffychat/utils/media_browser/media_classifier.dart';
import 'package:fluffychat/utils/media_browser/media_merge.dart';
import 'package:fluffychat/utils/media_browser/room_media_index.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

const _rooms = ['!imessage:x', '!whatsapp:x', '!matrix:x'];

/// The content of the [i]th event: of 20, 6 are images, 1 is a video, 1 a
/// file, 2 are text with a link and 10 are plain text, about what a chat
/// with a lot of photos looks like.
Map<String, Object?> _content(int i) {
  final slot = i % 20;
  if (slot < 6) {
    return {
      'msgtype': 'm.image',
      'body': 'IMG_$i.jpg',
      'url': 'mxc://example.org/image$i',
      'info': {
        'w': 4032,
        'h': 3024,
        'size': 2400000 + i,
        'mimetype': 'image/jpeg',
        'thumbnail_url': 'mxc://example.org/thumb$i',
        'thumbnail_info': {'w': 800, 'h': 600, 'mimetype': 'image/jpeg'},
      },
    };
  }
  if (slot == 6) {
    return {
      'msgtype': 'm.video',
      'body': 'VID_$i.mp4',
      'url': 'mxc://example.org/video$i',
      'info': {
        'duration': 8000 + i,
        'w': 1920,
        'h': 1080,
        'size': 9000000,
        'mimetype': 'video/mp4',
        'thumbnail_url': 'mxc://example.org/vthumb$i',
      },
    };
  }
  if (slot == 7) {
    return {
      'msgtype': 'm.file',
      'body': 'Document $i.pdf',
      'url': 'mxc://example.org/file$i',
      'info': {'size': 120000, 'mimetype': 'application/pdf'},
    };
  }
  if (slot < 10) {
    return {
      'msgtype': 'm.text',
      'body':
          'Have a look at https://site$i.example.com/article/$i when '
          'you get a minute.',
      'com.beeper.linkpreviews': [
        {
          'matched_url': 'https://site$i.example.com/article/$i',
          'og:title': 'Article number $i',
          'og:image': 'mxc://example.org/preview$i',
        },
      ],
    };
  }
  return {
    'msgtype': 'm.text',
    'body':
        'Message $i: nothing to see here, just the two of us talking '
        'about what to have for dinner tonight.',
  };
}

RawMediaEvent _raw(int i) => RawMediaEvent(
  eventId: '\$event$i',
  senderId: i.isEven ? '@alice:x' : '@me:x',
  timestamp: 1760000000000 - i * 60000,
  content: _content(i),
);

/// The stored events of one room behind the real database queries, and
/// nothing on the server.
class _StoredBackend implements RoomMediaBackend {
  _StoredBackend(this._store, this._roomId);

  final LocalMediaStore _store;
  final String _roomId;

  @override
  bool get encrypted => false;
  @override
  bool get hasLocal => true;
  @override
  String? get historyToken => null;

  @override
  Future<List<RawMediaEvent>> localPage(
    MediaEventStream stream, {
    int? beforeTimestamp,
    String? beforeEventId,
    required int limit,
  }) => _store.page(
    _roomId,
    stream,
    beforeTimestamp: beforeTimestamp,
    beforeEventId: beforeEventId,
    limit: limit,
  );

  @override
  Future<MediaEventPage> serverPage(
    MediaEventStream stream, {
    String? from,
    required int limit,
  }) async => const MediaEventPage([], null);

  @override
  Future<List<RawMediaEvent>> localSearch(
    List<String> words, {
    required int limit,
  }) => _store.search(_roomId, words, limit: limit);
}

double _median(List<double> values) {
  final sorted = [...values]..sort();
  return sorted[sorted.length ~/ 2];
}

String _ms(double value) => '${value.toStringAsFixed(2)} ms';

void main() {
  const eventCount = 2000;
  late Directory directory;
  late Database database;
  late LocalMediaStore store;

  setUpAll(() async {
    sqfliteFfiInit();
    directory = await Directory.systemTemp.createTemp('media_browser_bench');
    database = await databaseFactoryFfi.openDatabase(
      '${directory.path}/sdk.sqlite',
    );
    await database.execute(
      'CREATE TABLE box_events (k TEXT PRIMARY KEY NOT NULL, v TEXT)',
    );
    final batch = database.batch();
    for (var i = 0; i < eventCount; i++) {
      final room = _rooms[i % 3];
      final event = _raw(i);
      batch.insert('box_events', {
        'k': '$room|${event.eventId}',
        'v': jsonEncode({
          'type': 'm.room.message',
          'event_id': event.eventId,
          'room_id': room,
          'sender': event.senderId,
          'origin_server_ts': event.timestamp,
          'content': event.content,
          'unsigned': {'age': 1234},
          'status': 2,
        }),
      });
    }
    await batch.commit(noResult: true);
    store = LocalMediaStore(database);
  });

  tearDownAll(() async {
    await database.close();
    await directory.delete(recursive: true);
  });

  List<RoomMediaIndex> indexes() => [
    for (final room in _rooms)
      RoomMediaIndex(roomId: room, backend: _StoredBackend(store, room)),
  ];

  test('2,000 stored events in 3 channels', () async {
    // Warm up SQLite's page cache and the JIT, as an app that has been
    // running for a moment is.
    for (var i = 0; i < 3; i++) {
      final source = IndexedMediaBrowserSource(indexes());
      await source.loadMore(MediaKind.image);
      source.dispose();
    }

    final firstPage = <double>[];
    final everything = <double>[];
    final reopen = <double>[];
    var queries = 0;
    var images = 0;
    var total = 0;
    for (var run = 0; run < 15; run++) {
      final rooms = indexes();
      var source = IndexedMediaBrowserSource(rooms);
      var watch = Stopwatch()..start();
      await source.loadMore(MediaKind.image);
      firstPage.add(watch.elapsedMicroseconds / 1000);
      expect(
        source.items(MediaKind.image).value.length,
        greaterThanOrEqualTo(60),
      );

      watch = Stopwatch()..start();
      for (final kind in MediaKind.values) {
        while (source.hasMore(kind)) {
          await source.loadMore(kind, pageSize: 600);
        }
      }
      everything.add(watch.elapsedMicroseconds / 1000);
      images = source.items(MediaKind.image).value.length;
      total = rooms.fold(0, (sum, index) => sum + index.itemCount);
      queries = rooms.fold(0, (sum, index) => sum + index.localQueries);
      source.dispose();

      // The same indexes again, as the cache hands them out.
      watch = Stopwatch()..start();
      source = IndexedMediaBrowserSource(rooms);
      final shown = source.items(MediaKind.image).value.length;
      reopen.add(watch.elapsedMicroseconds / 1000);
      expect(shown, images);
      source.dispose();
    }
    expect(images, 600);
    expect(total, 1000);

    print('PERF first page of 60 images: ${_ms(_median(firstPage))}');
    print(
      'PERF every item of every kind ($total items, $images images, '
      '$queries queries): ${_ms(_median(everything))}',
    );
    print(
      'PERF reopen from the cache ($images images): ${_ms(_median(reopen))}',
    );
  });

  test('time on the UI isolate, without the database', () {
    final events = [for (var i = 0; i < eventCount; i++) _raw(i)];
    double time(void Function() body, {int runs = 200}) {
      for (var i = 0; i < 20; i++) {
        body();
      }
      final watch = Stopwatch()..start();
      for (var i = 0; i < runs; i++) {
        body();
      }
      return watch.elapsedMicroseconds / runs / 1000;
    }

    late List<List<MediaItem>> perRoom;
    final classify = time(() {
      perRoom = [for (final _ in _rooms) <MediaItem>[]];
      for (var i = 0; i < events.length; i++) {
        perRoom[i % 3].addAll(
          classifyMediaEvent(events[i], roomId: _rooms[i % 3]),
        );
      }
    });
    final images = [
      for (final room in perRoom)
        [
          for (final item in room)
            if (item.kind == MediaKind.image) item,
        ],
    ];
    late List<MediaItem> merged;
    final merge = time(() => merged = mergeNewestFirst(images));
    expect(merged, hasLength(600));

    final bodies = [
      for (final event in events)
        if (event.content['body'] case final String body) body,
    ];
    final characters = bodies.fold<int>(0, (sum, body) => sum + body.length);
    final links = time(() {
      for (final body in bodies) {
        extractLinks(body);
      }
    });

    // Ten times the items, for the growth of the merge.
    final random = Random(1);
    final large = [
      for (var room = 0; room < 3; room++)
        [
          for (var i = 0; i < 6667; i++)
            MediaItem(
              eventId: '\$r${room}e$i',
              roomId: _rooms[room],
              kind: MediaKind.image,
              sentAt: DateTime.fromMillisecondsSinceEpoch(
                random.nextInt(1 << 31),
              ),
              senderId: '@a:x',
            ),
        ]..sort(compareNewestFirst),
    ];
    final largeMerge = time(() => mergeNewestFirst(large), runs: 50);

    print('PERF classify $eventCount events: ${_ms(classify)}');
    print('PERF merge 600 images of 3 channels: ${_ms(merge)}');
    print('PERF merge 20,001 images of 3 channels: ${_ms(largeMerge)}');
    print(
      'PERF link extraction over ${bodies.length} bodies '
      '($characters characters): ${_ms(links)}',
    );
  });

  test('memory held per item', () {
    // Enough items for the growth of the process to stand out from the
    // noise: the resident set is read before and after, so this is a rough
    // figure and includes the content kept for opening an item.
    const count = 100000;
    final before = ProcessInfo.currentRss;
    final events = <String, RawMediaEvent>{};
    final items = <MediaItem>[];
    for (var i = 0; i < count; i++) {
      // Through JSON, as events come from the database and the server.
      final event = RawMediaEvent(
        eventId: '\$event$i',
        senderId: '@alice:x',
        timestamp: 1760000000000 - i,
        content:
            jsonDecode(jsonEncode(_content(i - i % 20)))
                as Map<String, Object?>,
      );
      events[event.eventId] = event;
      items.addAll(classifyMediaEvent(event, roomId: _rooms[0]));
    }
    final grown = ProcessInfo.currentRss - before;
    expect(items, hasLength(count));
    expect(events, hasLength(count));
    print(
      'PERF resident memory for $count images and their event content: '
      '${(grown / 1024 / 1024).toStringAsFixed(1)} MiB, '
      '${(grown / count).round()} bytes per item',
    );
  });
}
