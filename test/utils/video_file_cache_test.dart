// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:io';
import 'dart:typed_data';

import 'package:fluffychat/utils/video_file_cache.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:matrix/matrix.dart';

import 'message_search/search_test_client.dart';

CachedVideo video(String path, int size, int usedMinutesAgo) => (
  path: path,
  size: size,
  used: DateTime(2026, 11, 29).subtract(Duration(minutes: usedMinutesAgo)),
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('videosToEvict', () {
    test('keeps everything that fits', () {
      expect(
        videosToEvict([video('a', 10, 1), video('b', 10, 2)], maxBytes: 20),
        isEmpty,
      );
    });

    test('drops the video used longest ago first, until it fits', () {
      final files = [video('new', 10, 1), video('old', 10, 9), video('mid', 10, 5)];
      expect(videosToEvict(files, maxBytes: 20), ['old']);
      expect(videosToEvict(files, maxBytes: 10), ['old', 'mid']);
    });

    test('never drops the file just written, though it alone is over', () {
      final files = [video('fresh', 100, 0), video('old', 10, 9)];
      expect(videosToEvict(files, maxBytes: 50, keep: 'fresh'), ['old']);
    });
  });

  group('VideoFileCache', () {
    late Directory directory;
    late Event event;

    setUp(() async {
      directory = await Directory.systemTemp.createTemp('video_cache_test');
      VideoFileCache.debugDirectory = directory;
      final client = await createSearchTestClient();
      event = Event(
        content: {
          'msgtype': MessageTypes.Video,
          'body': 'clip.mp4',
          'url': 'mxc://example.org/clip',
        },
        type: EventTypes.Message,
        eventId: r'$clip',
        senderId: client.userID!,
        originServerTs: DateTime(2026, 11, 29),
        room: client.rooms.firstWhere((room) => !room.isSpace),
      );
    });

    tearDown(() async {
      VideoFileCache.debugDirectory = null;
      await directory.delete(recursive: true);
    });

    test('a miss is null, a stored video is found by its address', () async {
      expect(await VideoFileCache.existing(event), isNull);
      final stored = await VideoFileCache.store(
        event,
        Uint8List.fromList([1, 2, 3]),
      );
      expect(stored.path.endsWith('.mp4'), isTrue);
      final found = await VideoFileCache.existing(event);
      expect(found?.path, stored.path);
      expect(await found!.readAsBytes(), [1, 2, 3]);
    });

    test('the name is the same on every call', () {
      expect(VideoFileCache.fileName(event), VideoFileCache.fileName(event));
    });
  });
}
