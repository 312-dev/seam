// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:io';

import 'package:fluffychat/utils/download_progress.dart';
import 'package:fluffychat/utils/video_file_cache.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:matrix/matrix.dart';

import 'download_progress_fixtures.dart';
import 'message_search/search_test_client.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory directory;
  late Room room;
  final hub = DownloadProgressHub.shared;

  setUp(() async {
    directory = await Directory.systemTemp.createTemp('download_progress');
    VideoFileCache.debugDirectory = directory;
    final client = await createSearchTestClient();
    room = client.rooms.firstWhere((room) => !room.isSpace);
  });

  tearDown(() async {
    VideoFileCache.debugDirectory = null;
    await directory.delete(recursive: true);
  });

  GatedDownloadEvent clip(String id, {int? size = 10000}) => GatedDownloadEvent(
    id: id,
    room: room,
    size: size,
    msgtype: MessageTypes.Video,
    body: 'clip.mp4',
  );

  group('fan-out of one video download', () {
    test('a caller that joins late hears the progress so far and what '
        'follows', () async {
      final event = clip('late');
      final first = <int>[];
      final second = <int>[];
      final starter = VideoFileCache.fetch(
        event,
        onDownloadProgress: first.add,
      );
      await event.started();
      event.emit(4000);
      expect(first.last, 4000);

      final joiner = VideoFileCache.fetch(
        event,
        onDownloadProgress: second.add,
      );
      // The progress so far, at once.
      expect(second, [4000]);
      event.emit(6000);
      expect(first.last, 6000);
      expect(second.last, 6000);

      event.finish();
      expect((await starter).path, (await joiner).path);
      expect(event.downloads, 1);
    });

    test('a caller that joins before the download has begun hears it '
        'begin', () async {
      final event = clip('early');
      final heard = <int>[];
      final starter = VideoFileCache.fetch(event);
      // Still looking for a stored file.
      final joiner = VideoFileCache.fetch(
        event,
        onDownloadProgress: heard.add,
      );
      await event.started();
      event.emit(5000);
      expect(heard, contains(5000));
      event.finish();
      await Future.wait([starter, joiner]);
    });

    test('progress comes by the whole percent, not by the chunk', () async {
      final event = clip('throttle');
      final heard = <int>[];
      final done = VideoFileCache.fetch(event, onDownloadProgress: heard.add);
      await event.started();
      // 10000 chunks of one byte.
      for (var i = 1; i <= 10000; i++) {
        event.emit(i);
      }
      expect(heard.length, lessThanOrEqualTo(102));
      expect(heard.last, 10000);
      event.finish();
      await done;
    });

    test('listeners are released when the download ends', () async {
      final event = clip('release');
      final key = DownloadProgressHub.fetchKey(event);
      final done = VideoFileCache.fetch(event, onDownloadProgress: (_) {});
      final joined = VideoFileCache.fetch(event, onDownloadProgress: (_) {});
      await event.started();
      expect(hub.listenerCount(key), 2);
      expect(hub.isActive(key), isTrue);
      event.finish();
      await Future.wait([done, joined]);
      expect(hub.listenerCount(key), 0);
      expect(hub.isActive(key), isFalse);
    });

    test('listeners are released when the download fails, and every '
        'caller hears the failure', () async {
      final event = clip('fails');
      final key = DownloadProgressHub.fetchKey(event);
      final first = VideoFileCache.fetch(event, onDownloadProgress: (_) {});
      final second = VideoFileCache.fetch(event, onDownloadProgress: (_) {});
      final failures = [
        expectLater(first, throwsA(isA<StateError>())),
        expectLater(second, throwsA(isA<StateError>())),
      ];
      await event.started();
      event.emit(1000);
      event.fail(StateError('offline'));
      await Future.wait(failures);
      await pumpEventQueue();
      expect(hub.listenerCount(key), 0);
      expect(hub.isActive(key), isFalse);

      // A later try starts a new download (the gate stays failed, so it
      // fails the same way).
      await expectLater(VideoFileCache.fetch(event), throwsA(isA<StateError>()));
      expect(event.downloads, 2);
    });

    test('a listener that throws breaks neither the download nor the other '
        'listeners', () async {
      final event = clip('throws');
      final heard = <int>[];
      final bad = VideoFileCache.fetch(
        event,
        onDownloadProgress: (_) => throw StateError('unmounted'),
      );
      final good = VideoFileCache.fetch(event, onDownloadProgress: heard.add);
      await event.started();
      event.emit(2000);
      event.emit(3000);
      event.finish();
      expect((await bad).path, (await good).path);
      expect(heard.last, 3000);
    });

    test('a download of unknown size reports no fraction', () async {
      final event = clip('unknown', size: null);
      final states = <DownloadProgress?>[];
      final key = DownloadProgressHub.fetchKey(event);
      final stop = hub.listen(key, states.add);
      final done = VideoFileCache.fetch(event);
      await event.started();
      event.emit(123456);
      expect(hub.progressOf(key)?.fraction, isNull);
      expect(hub.progressOf(key)?.received, 123456);
      event.finish();
      await done;
      stop();
      expect(states.last, isNull);
    });
  });
}
