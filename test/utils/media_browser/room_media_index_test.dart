// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';

import 'package:fluffychat/utils/media_browser/media_browser_source.dart';
import 'package:fluffychat/utils/media_browser/room_media_index.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fake_media_backend.dart';

List<String> _ids(List<MediaItem> items) => [
  for (final item in items) item.eventId,
];

RoomMediaIndex _index(
  FakeMediaBackend backend, {
  int localPageSize = 3,
  int attachmentPageSize = 2,
  int textPageSize = 4,
}) => RoomMediaIndex(
  roomId: '!r:x',
  backend: backend,
  localPageSize: localPageSize,
  attachmentPageSize: attachmentPageSize,
  textPageSize: textPageSize,
);

void main() {
  test('reads nothing until asked', () {
    final backend = FakeMediaBackend(local: [imageEvent('a', 1)]);
    final index = _index(backend);
    expect(index.items(MediaKind.image), isEmpty);
    expect(index.hasMore(MediaKind.image), isTrue);
    expect(index.hasLoaded(MediaKind.image), isFalse);
    expect(backend.localCalls + backend.serverCalls, 0);
  });

  test('pages through the device first, then the server, to the end', () async {
    final backend = FakeMediaBackend(
      local: [for (var i = 10; i > 5; i--) imageEvent('l$i', i)],
      server: [for (var i = 5; i > 0; i--) imageEvent('s$i', i)],
    );
    final index = _index(backend);

    await index.loadNext(MediaKind.image);
    expect(_ids(index.items(MediaKind.image)), ['l10', 'l9', 'l8']);
    expect(index.watermark(MediaKind.image), 8);
    expect(backend.serverCalls, 0);

    await index.loadNext(MediaKind.image);
    expect(_ids(index.items(MediaKind.image)), ['l10', 'l9', 'l8', 'l7', 'l6']);
    expect(index.hasMore(MediaKind.image), isTrue);
    expect(backend.serverCalls, 0);

    // The server is asked from the token of the stored history's start.
    await index.loadNext(MediaKind.image);
    expect(backend.serverTokens, ['start']);
    expect(index.items(MediaKind.image), hasLength(7));

    await index.loadNext(MediaKind.image);
    expect(index.hasMore(MediaKind.image), isTrue);
    await index.loadNext(MediaKind.image);
    expect(index.hasMore(MediaKind.image), isFalse);
    expect(_ids(index.items(MediaKind.image)), [
      'l10', 'l9', 'l8', 'l7', 'l6', 's5', 's4', 's3', 's2', 's1', //
    ]);

    final calls = backend.serverCalls;
    await index.loadNext(MediaKind.image);
    expect(backend.serverCalls, calls);
  });

  test('goes on to the server when the device has nothing', () async {
    final backend = FakeMediaBackend(
      server: [imageEvent('s2', 2), imageEvent('s1', 1)],
    );
    final index = _index(backend);
    await index.loadNext(MediaKind.image);
    expect(_ids(index.items(MediaKind.image)), ['s2', 's1']);
    expect((backend.localCalls, backend.serverCalls), (1, 1));
  });

  test('starts at the newest event without a database', () async {
    final backend = FakeMediaBackend(
      hasLocal: false,
      server: [imageEvent('s2', 2), imageEvent('s1', 1)],
    )..historyToken = null;
    final index = _index(backend);
    await index.loadNext(MediaKind.image);
    expect(backend.serverTokens, [null]);
    expect(backend.localCalls, 0);
    expect(index.items(MediaKind.image), hasLength(2));
  });

  test('lists an event the device and the server both have once', () async {
    // No history token: the server starts at the newest event and sends
    // the stored ones again.
    final backend = FakeMediaBackend(
      local: [imageEvent('l3', 3), imageEvent('l2', 2)],
      server: [imageEvent('s1', 1)],
    )..historyToken = null;
    final index = _index(backend, attachmentPageSize: 10);
    await index.loadNext(MediaKind.image);
    await index.loadNext(MediaKind.image);
    expect(_ids(index.items(MediaKind.image)), ['l3', 'l2', 's1']);
    expect(index.itemCount, 3);
  });

  test('reads attachments and text as separate streams', () async {
    final backend = FakeMediaBackend(
      local: [
        imageEvent('i', 5),
        videoEvent('v', 4),
        textEvent('t', 3, 'see https://a.example'),
        textEvent('plain', 2, 'no link here'),
      ],
    );
    final index = _index(backend, localPageSize: 10);
    await index.loadNext(MediaKind.image);
    // The video came with the image's stream, the link did not.
    expect(_ids(index.items(MediaKind.video)), ['v']);
    expect(index.hasLoaded(MediaKind.video), isTrue);
    expect(index.items(MediaKind.link), isEmpty);
    expect(index.hasLoaded(MediaKind.link), isFalse);

    await index.loadNext(MediaKind.link);
    expect(
      index.items(MediaKind.link).single.url.toString(),
      'https://a.example',
    );
    expect(index.eventById('plain'), isNull);
    expect(index.eventById('t'), isNotNull);
  });

  test('reads an encrypted room as one stream', () async {
    final backend = FakeMediaBackend(
      encrypted: true,
      local: [imageEvent('i', 5), textEvent('t', 3, 'see https://a.example')],
    );
    final index = _index(backend, localPageSize: 10);
    await index.loadNext(MediaKind.link);
    expect(index.items(MediaKind.image), hasLength(1));
    expect(index.items(MediaKind.link), hasLength(1));
    expect(backend.localCalls, 1);
  });

  test('shares one read between calls made while it runs', () async {
    final backend = FakeMediaBackend(
      hasLocal: false,
      server: [imageEvent('s2', 2), videoEvent('s1', 1)],
    )..gate = Completer();
    final index = _index(backend);
    final first = index.loadNext(MediaKind.image);
    final second = index.loadNext(MediaKind.video);
    await Future<void>.delayed(Duration.zero);
    expect(backend.serverCalls, 1);
    backend.gate!.complete();
    await Future.wait([first, second]);
    expect(backend.serverCalls, 1);
    expect(index.itemCount, 2);
  });

  test('reads the same page again after a failure', () async {
    final backend = FakeMediaBackend(
      hasLocal: false,
      server: [imageEvent('s2', 2), imageEvent('s1', 1)],
    )..failure = StateError('offline');
    final index = _index(backend);
    await expectLater(index.loadNext(MediaKind.image), throwsStateError);
    expect(index.hasMore(MediaKind.image), isTrue);
    backend.failure = null;
    await index.loadNext(MediaKind.image);
    expect(backend.serverTokens, ['start', 'start']);
    expect(index.items(MediaKind.image), hasLength(2));
  });

  test('replaces the list on a change and tells its listeners', () async {
    final backend = FakeMediaBackend(
      local: [for (var i = 6; i > 0; i--) imageEvent('l$i', i)],
    );
    final index = _index(backend);
    final changes = <Set<MediaKind>>[];
    index.addListener(changes.add);
    await index.loadNext(MediaKind.image);
    final first = index.items(MediaKind.image);
    await index.loadNext(MediaKind.image);
    expect(index.items(MediaKind.image), isNot(same(first)));
    expect(first, hasLength(3));
    expect(changes, [
      {MediaKind.image},
      {MediaKind.image},
    ]);
    expect(
      () => index.items(MediaKind.image).add(first.first),
      throwsA(anything),
    );
  });

  test('lists a new message first and takes a deleted one out', () async {
    final backend = FakeMediaBackend(local: [imageEvent('l1', 1)]);
    final index = _index(backend);
    await index.loadNext(MediaKind.image);
    index.addLive(imageEvent('new', 9));
    index.addLive(imageEvent('new', 9));
    index.addLive(textEvent('t', 10, 'https://a.example https://b.example'));
    expect(_ids(index.items(MediaKind.image)), ['new', 'l1']);
    expect(index.items(MediaKind.link), hasLength(2));

    index.remove('new');
    index.remove('t');
    expect(_ids(index.items(MediaKind.image)), ['l1']);
    expect(index.items(MediaKind.link), isEmpty);
    expect(index.itemCount, 1);
    expect(index.eventById('new'), isNull);
  });

  test('searches what is loaded and what is stored', () async {
    final backend = FakeMediaBackend(
      local: [
        imageEvent('beach', 5),
        textEvent('t', 4, 'Beach house https://rentals.example/beach'),
        textEvent('other', 3, 'beach day, see https://weather.example'),
        textEvent('plain', 2, 'beach without a link'),
        imageEvent('mountain', 2),
      ],
      server: [imageEvent('beach_old', 1)],
    );
    final index = _index(backend, localPageSize: 10);
    // Nothing loaded: the stored events are still found.
    var found = await index.search(mediaSearchWords('BEACH'));
    // The text sent with a link is its caption, so it counts.
    expect(_ids(found), ['beach', 't', 'other']);
    // A result that is not in the index can be opened all the same.
    expect(index.eventById('t'), isNotNull);
    expect(index.itemCount, 0);

    await index.loadNext(MediaKind.image);
    await index.loadNext(MediaKind.image);
    found = await index.search(mediaSearchWords('beach'));
    expect(_ids(found), ['beach', 't', 'other', 'beach_old']);
    expect(await index.search(mediaSearchWords('beach rentals')), hasLength(1));
  });
}
