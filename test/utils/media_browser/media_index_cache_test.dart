// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:convert';

import 'package:fluffychat/utils/media_browser/media_browser_source.dart';
import 'package:fluffychat/utils/media_browser/media_browser_sources.dart';
import 'package:fluffychat/utils/media_browser/media_index_cache.dart';
import 'package:fluffychat/utils/media_browser/room_media_index.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:matrix/matrix.dart' hide MediaKind;

import '../merged_contacts/fake_rooms.dart';
import 'fake_media_backend.dart';

void main() {
  late Client client;
  late Map<String, FakeMediaBackend> backends;
  late int created;

  MediaIndexCache cache({int maxIdleRooms = 2, int maxIdleItems = 100}) =>
      MediaIndexCache(
        maxIdleRooms: maxIdleRooms,
        maxIdleItems: maxIdleItems,
        create: (room) {
          created++;
          return RoomMediaIndex(
            roomId: room.id,
            backend: backends[room.id] ??= FakeMediaBackend(
              local: [
                for (var i = 5; i > 0; i--) imageEvent('${room.id}$i', i),
              ],
            ),
          );
        },
      );

  Room room(String id) => Room(id: id, client: client);

  MediaBrowserSource open(MediaIndexCache cache, Room room) =>
      IndexedMediaBrowserSource([cache.acquire(room)], release: cache.release);

  setUp(() async {
    client = await fakeMergedClient();
    backends = {};
    created = 0;
  });

  tearDown(() => client.dispose());

  test('reopening a room shows its media without reading again', () async {
    final indexes = cache();
    final first = open(indexes, room('!a:x'));
    await first.loadMore(MediaKind.image);
    expect(first.items(MediaKind.image).value, hasLength(5));
    first.dispose();
    final backend = backends['!a:x']!;
    final reads = (backend.localCalls, backend.serverCalls);

    final second = open(indexes, room('!a:x'));
    // Before any call to loadMore, and from the same list object.
    expect(second.items(MediaKind.image).value, hasLength(5));
    expect(second.knownCount(MediaKind.image), 5);
    expect((backend.localCalls, backend.serverCalls), reads);
    expect(created, 1);
    second.dispose();
  });

  test('two sources of one room share its index', () {
    final indexes = cache();
    final a = indexes.acquire(room('!a:x'));
    final b = indexes.acquire(room('!a:x'));
    expect(b, same(a));
    indexes.release(a);
    // Still in use by the other, so it is kept whatever the limits are.
    expect(indexes.contains('!a:x'), isTrue);
    indexes.release(b);
  });

  test('keeps the rooms used last and drops the rest', () {
    final indexes = cache();
    for (final id in ['!a:x', '!b:x', '!c:x']) {
      indexes.release(indexes.acquire(room(id)));
    }
    expect(indexes.contains('!a:x'), isFalse);
    expect(indexes.contains('!b:x'), isTrue);
    expect(indexes.contains('!c:x'), isTrue);

    // Using B again makes C the one used longest ago.
    indexes.release(indexes.acquire(room('!b:x')));
    indexes.release(indexes.acquire(room('!d:x')));
    expect(indexes.contains('!b:x'), isTrue);
    expect(indexes.contains('!c:x'), isFalse);
    expect(indexes.length, 2);
  });

  test('never drops an index in use', () {
    final indexes = cache(maxIdleRooms: 0);
    final held = indexes.acquire(room('!a:x'));
    indexes.release(indexes.acquire(room('!b:x')));
    expect(indexes.contains('!a:x'), isTrue);
    expect(indexes.contains('!b:x'), isFalse);
    indexes.release(held);
    expect(indexes.length, 0);
  });

  test('keeps no more items than the limit between the idle rooms', () async {
    final indexes = cache(maxIdleRooms: 5, maxIdleItems: 12);
    for (final id in ['!a:x', '!b:x', '!c:x']) {
      final index = indexes.acquire(room(id));
      await index.loadNext(MediaKind.image);
      expect(index.itemCount, 5);
      indexes.release(index);
    }
    // Three rooms of 5 items are 15: the one used longest ago goes.
    expect(indexes.contains('!a:x'), isFalse);
    expect(indexes.contains('!b:x'), isTrue);
    expect(indexes.contains('!c:x'), isTrue);
  });

  test('does not keep an index that is larger than the limit', () async {
    final indexes = cache(maxIdleItems: 4);
    final index = indexes.acquire(room('!a:x'));
    await index.loadNext(MediaKind.image);
    expect(index.itemCount, 5);
    indexes.release(index);
    expect(indexes.contains('!a:x'), isFalse);
  });

  test('a kept index follows new and deleted messages', () async {
    final indexes = cache();
    final index = indexes.acquire(room('!a:x'));
    await index.loadNext(MediaKind.image);
    indexes.release(index);

    final a = room('!a:x');
    indexes.handleEvent(
      Event(
        content: {'msgtype': 'm.image', 'body': 'n.jpg', 'url': 'mxc://x/n'},
        type: EventTypes.Message,
        eventId: r'$new',
        senderId: '@a:x',
        originServerTs: DateTime.fromMillisecondsSinceEpoch(99),
        room: a,
      ),
    );
    // A message of a room that is not cached is not looked at.
    indexes.handleEvent(
      Event(
        content: {'msgtype': 'm.image', 'body': 'n.jpg', 'url': 'mxc://x/n'},
        type: EventTypes.Message,
        eventId: r'$other',
        senderId: '@a:x',
        originServerTs: DateTime.fromMillisecondsSinceEpoch(99),
        room: room('!z:x'),
      ),
    );
    expect(index.items(MediaKind.image).first.eventId, r'$new');
    expect(index.itemCount, 6);

    indexes.handleEvent(
      Event(
        content: {'redacts': r'$new'},
        type: EventTypes.Redaction,
        eventId: r'$redaction',
        senderId: '@a:x',
        originServerTs: DateTime.fromMillisecondsSinceEpoch(100),
        room: a,
      ),
    );
    expect(index.itemCount, 5);
  });

  test('a gap in the sync makes the next use read the room again', () {
    final indexes = cache();
    final first = indexes.acquire(room('!a:x'));
    indexes.handleGap('!a:x');
    // The source that holds it can go on and release it.
    indexes.release(first);
    expect(indexes.contains('!a:x'), isFalse);
    final second = indexes.acquire(room('!a:x'));
    expect(second, isNot(same(first)));
    expect(created, 2);
    indexes.release(second);
  });

  test('a room source reads the SDK database and rebuilds events', () async {
    final a = room('!a:x');
    final database = (client.database as MatrixSdkDatabase).database!;
    Future<void> store(String id, int ts, Map<String, Object?> content) =>
        database.insert('box_events', {
          'k': '!a:x|$id',
          'v': jsonEncode({
            'type': 'm.room.message',
            'event_id': id,
            'room_id': '!a:x',
            'sender': '@a:x',
            'origin_server_ts': ts,
            'content': content,
            'status': 2,
          }),
        });
    await store(r'$image', 2, {
      'msgtype': 'm.image',
      'body': 'a.jpg',
      'url': 'mxc://x/a',
      'info': {'thumbnail_url': 'mxc://x/thumb'},
    });
    await store(r'$text', 1, {'msgtype': 'm.text', 'body': 'hello'});

    final source = MediaBrowserSource.room(a);
    // The client is not logged in, so the request for older events fails.
    // What the database had is listed all the same.
    await source.loadMore(MediaKind.image);
    final item = source.items(MediaKind.image).value.single;
    expect(item.eventId, r'$image');
    expect(item.roomId, '!a:x');

    final event = source.eventFor(item)!;
    expect(event.room, same(a));
    expect(event.eventId, r'$image');
    expect(event.messageType, MessageTypes.Image);
    expect(event.attachmentMxcUrl, Uri.parse('mxc://x/a'));
    expect(event.thumbnailMxcUrl, Uri.parse('mxc://x/thumb'));
    expect(event.originServerTs.millisecondsSinceEpoch, 2);
    source.dispose();
  });

  test('the factories build sources on the client cache', () async {
    final a = room('!a:x');
    final source = MediaBrowserSource.room(a);
    expect(MediaIndexCache.forClient(client).contains('!a:x'), isTrue);
    expect(source.items(MediaKind.image).value, isEmpty);
    expect(source.hasMore(MediaKind.image), isTrue);
    expect(source.knownCount(MediaKind.image), isNull);
    source.dispose();
  });
}
