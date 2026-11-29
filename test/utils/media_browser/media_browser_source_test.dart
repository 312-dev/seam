// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';

import 'package:fluffychat/utils/media_browser/media_browser_source.dart';
import 'package:fluffychat/utils/media_browser/media_browser_sources.dart';
import 'package:fluffychat/utils/media_browser/room_media_index.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fake_media_backend.dart';

List<String> _ids(List<MediaItem> items) => [
  for (final item in items) item.eventId,
];

RoomMediaIndex _index(String room, FakeMediaBackend backend, {int page = 3}) =>
    RoomMediaIndex(
      roomId: room,
      backend: backend,
      localPageSize: page,
      attachmentPageSize: page,
      textPageSize: page,
    );

/// A room with one image per timestamp, named `<name><timestamp>`, all of
/// them on the server only.
FakeMediaBackend _images(String name, List<int> timestamps) => FakeMediaBackend(
  hasLocal: false,
  server: [for (final ts in timestamps) imageEvent('$name$ts', ts)],
);

void main() {
  group('one room', () {
    test('pages by the size asked for and reports the end', () async {
      final backend = _images('a', [for (var i = 10; i > 0; i--) i]);
      final source = IndexedMediaBrowserSource([_index('!a:x', backend)]);
      final images = source.items(MediaKind.image);
      expect(images.value, isEmpty);
      expect(source.knownCount(MediaKind.image), isNull);
      expect(source.hasMore(MediaKind.image), isTrue);

      // A page of 5 takes two reads of 3.
      await source.loadMore(MediaKind.image, pageSize: 5);
      expect(images.value, hasLength(6));
      expect(source.knownCount(MediaKind.image), 6);
      expect(source.hasMore(MediaKind.image), isTrue);

      await source.loadMore(MediaKind.image, pageSize: 60);
      expect(_ids(images.value), [for (var i = 10; i > 0; i--) 'a$i']);
      expect(source.hasMore(MediaKind.image), isFalse);
      expect(source.knownCount(MediaKind.image), 10);
      source.dispose();
    });

    test('notifies listeners once per page read', () async {
      final backend = _images('a', [for (var i = 6; i > 0; i--) i]);
      final source = IndexedMediaBrowserSource([_index('!a:x', backend)]);
      var notified = 0;
      source.items(MediaKind.image).addListener(() => notified++);
      await source.loadMore(MediaKind.image, pageSize: 3);
      expect(notified, 1);
      source.dispose();
    });

    test('shares a run between calls for the same kind', () async {
      final backend = _images('a', [3, 2, 1])..gate = Completer();
      final source = IndexedMediaBrowserSource([_index('!a:x', backend)]);
      final first = source.loadMore(MediaKind.image);
      final second = source.loadMore(MediaKind.image);
      expect(second, same(first));
      backend.gate!.complete();
      await first;
      expect(backend.serverCalls, 1);
      source.dispose();
    });

    test('returns with what it has when a kind is rare', () async {
      // One link in 40 text messages, read 3 at a time: the page of 60
      // cannot be filled, and the call must not read the whole history
      // before it shows the link it found.
      final backend = FakeMediaBackend(
        hasLocal: false,
        server: [
          for (var i = 40; i > 0; i--)
            textEvent('t$i', i, i == 30 ? 'https://a.example' : 'hello $i'),
        ],
      );
      final source = IndexedMediaBrowserSource([_index('!a:x', backend)]);
      await source.loadMore(MediaKind.link);
      expect(source.items(MediaKind.link).value, hasLength(1));
      expect(source.hasMore(MediaKind.link), isTrue);
      expect(backend.serverCalls, 4);
      source.dispose();
    });

    test('throws when nothing could be loaded, and retries', () async {
      final backend = _images('a', [2, 1])..failure = StateError('offline');
      final source = IndexedMediaBrowserSource([_index('!a:x', backend)]);
      await expectLater(source.loadMore(MediaKind.image), throwsStateError);
      expect(source.hasMore(MediaKind.image), isTrue);
      backend.failure = null;
      await source.loadMore(MediaKind.image);
      expect(source.items(MediaKind.image).value, hasLength(2));
      source.dispose();
    });
  });

  group('several rooms', () {
    test('lists only what every room has been read down to', () async {
      // A is read 3 at a time: 20, 18, 16. B: 19, 9, 8. After one read of
      // each, B is read down to 8 and A only to 16, so B's 9 and 8 wait:
      // A could still hold something between 16 and 9, and it does (14).
      final a = _images('a', [20, 18, 16, 14, 12, 10, 4, 3, 2]);
      final b = _images('b', [19, 9, 8, 7, 6, 5]);
      final source = IndexedMediaBrowserSource([
        _index('!a:x', a),
        _index('!b:x', b),
      ]);
      final images = source.items(MediaKind.image);

      await source.loadMore(MediaKind.image, pageSize: 4);
      expect(_ids(images.value), ['a20', 'b19', 'a18', 'a16']);
      // Both rooms were read at once, and once.
      expect((a.serverCalls, b.serverCalls), (1, 1));

      // The next page reads A, the room that holds the list back.
      await source.loadMore(MediaKind.image, pageSize: 3);
      expect(_ids(images.value), [
        'a20', 'b19', 'a18', 'a16', 'a14', 'a12', 'a10', //
      ]);
      expect((a.serverCalls, b.serverCalls), (2, 1));

      // Held items count as known before they are listed.
      expect(source.knownCount(MediaKind.image), 9);

      await source.loadMore(MediaKind.image, pageSize: 60);
      expect(_ids(images.value), [
        'a20', 'b19', 'a18', 'a16', 'a14', 'a12', 'a10', //
        'b9', 'b8', 'b7', 'b6', 'b5', 'a4', 'a3', 'a2',
      ]);
      expect(source.hasMore(MediaKind.image), isFalse);
      expect(source.knownCount(MediaKind.image), 15);
      source.dispose();
    });

    test('only ever grows at the end while paging', () async {
      final rooms = [
        _images('a', [for (var i = 0; i < 40; i++) 1000 - i * 7]),
        _images('b', [for (var i = 0; i < 40; i++) 990 - i * 3]),
        _images('c', [for (var i = 0; i < 40; i++) 700 - i * 11]),
      ];
      final source = IndexedMediaBrowserSource([
        for (final (i, backend) in rooms.indexed) _index('!$i:x', backend),
      ]);
      final images = source.items(MediaKind.image);
      var before = <String>[];
      while (source.hasMore(MediaKind.image)) {
        await source.loadMore(MediaKind.image, pageSize: 10);
        final now = _ids(images.value);
        expect(now.sublist(0, before.length), before);
        before = now;
      }
      expect(before, hasLength(120));
      final times = [
        for (final item in images.value) item.sentAt.millisecondsSinceEpoch,
      ];
      expect(times, [...times]..sort((a, b) => b.compareTo(a)));
      source.dispose();
    });

    test('a room that fails does not hide the others', () async {
      final a = _images('a', [20, 18, 16]);
      final b = _images('b', [19, 9, 8])..failure = StateError('offline');
      final source = IndexedMediaBrowserSource([
        _index('!a:x', a),
        _index('!b:x', b),
      ]);
      // Something was loaded, so the failure is not thrown.
      await source.loadMore(MediaKind.image);
      expect(_ids(source.items(MediaKind.image).value), ['a20', 'a18', 'a16']);
      expect(source.hasMore(MediaKind.image), isTrue);

      b.failure = null;
      await source.loadMore(MediaKind.image);
      expect(_ids(source.items(MediaKind.image).value), [
        'a20', 'b19', 'a18', 'a16', 'b9', 'b8', //
      ]);
      expect(source.hasMore(MediaKind.image), isFalse);
      source.dispose();
    });

    test('throws when every room fails', () async {
      final a = _images('a', [2])..failure = StateError('offline');
      final b = _images('b', [1])..failure = StateError('offline');
      final source = IndexedMediaBrowserSource([
        _index('!a:x', a),
        _index('!b:x', b),
      ]);
      await expectLater(source.loadMore(MediaKind.image), throwsStateError);
      source.dispose();
    });

    test('searches every room', () async {
      final a = FakeMediaBackend(local: [imageEvent('cat_a', 5)]);
      final b = FakeMediaBackend(
        local: [imageEvent('cat_b', 7), imageEvent('dog', 6)],
      );
      final source = IndexedMediaBrowserSource([
        _index('!a:x', a),
        _index('!b:x', b),
      ]);
      expect(_ids(await source.search('cat')), ['cat_b', 'cat_a']);
      expect(await source.search('  '), isEmpty);
      source.dispose();
    });
  });

  group('dispose', () {
    test('stops reading and drops what a running request brings', () async {
      final backend = _images('a', [for (var i = 30; i > 0; i--) i])
        ..gate = Completer();
      final index = _index('!a:x', backend);
      final released = <RoomMediaIndex>[];
      final source = IndexedMediaBrowserSource([index], release: released.add);
      final images = source.items(MediaKind.image);
      var notified = 0;
      images.addListener(() => notified++);

      final load = source.loadMore(MediaKind.image, pageSize: 30);
      await Future<void>.delayed(Duration.zero);
      expect(backend.serverCalls, 1);

      source.dispose();
      expect(released, [index]);
      expect(index.hasListeners, isFalse);

      backend.gate!.complete();
      await load;
      // The request that was running finished and nothing followed it,
      // though the page of 30 was not full.
      expect(backend.serverCalls, 1);
      expect(notified, 0);
      // The index kept what the request brought, for the next source.
      expect(index.items(MediaKind.image), hasLength(3));

      await source.loadMore(MediaKind.image);
      expect(backend.serverCalls, 1);
      expect(await source.search('a'), isEmpty);
    });
  });
}
