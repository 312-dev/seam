// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:fluffychat/utils/video_auto_download.dart';
import 'package:fluffychat/utils/video_prefetcher.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:matrix/matrix.dart';

import 'message_search/search_test_client.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Room room;

  setUpAll(() async {
    final client = await createSearchTestClient();
    room = client.rooms.firstWhere((room) => !room.isSpace);
  });

  Event video(String id, {bool thumbnail = false, int? size = 3000000}) =>
      Event(
        content: {
          'msgtype': MessageTypes.Video,
          'body': '$id.mp4',
          'url': 'mxc://example.org/$id',
          'info': {
            'size': ?size,
            if (thumbnail) 'thumbnail_url': 'mxc://example.org/${id}t',
          },
        },
        type: EventTypes.Message,
        eventId: '\$$id',
        senderId: room.client.userID!,
        originServerTs: DateTime(2026, 11, 29),
        room: room,
      );

  final poster = Uint8List.fromList([7, 7]);

  /// A prefetcher whose downloads and frame cuts are recorded, with the
  /// disk holding [files] and [posters] (by event ID) to begin with.
  ({
    VideoPrefetcher prefetcher,
    List<String> downloads,
    List<String> cuts,
    Map<String, Completer<void>> gates,
  })
  rig({
    VideoAutoDownload setting = VideoAutoDownload.always,
    bool metered = false,
    Set<String> files = const {},
    Set<String> posters = const {},
    Set<String> failing = const {},
    bool gated = false,
  }) {
    final downloads = <String>[];
    final cuts = <String>[];
    final gates = <String, Completer<void>>{};
    final prefetcher = VideoPrefetcher(
      setting: () => setting,
      isMetered: () async => metered,
      existingFile: (event) async =>
          files.contains(event.eventId) ? File('/v/${event.eventId}') : null,
      storedPoster: (event) async =>
          posters.contains(event.eventId) ? poster : null,
      download: (event) async {
        downloads.add(event.eventId);
        if (gated) await (gates[event.eventId] = Completer<void>()).future;
        if (failing.contains(event.eventId)) throw const SocketException('x');
        return File('/v/${event.eventId}');
      },
      makePoster: (event, path) async {
        cuts.add(event.eventId);
        return poster;
      },
    );
    return (
      prefetcher: prefetcher,
      downloads: downloads,
      cuts: cuts,
      gates: gates,
    );
  }

  test('downloads a video with no thumbnail and answers its poster', () async {
    final r = rig();
    expect(await r.prefetcher.request(video('a')).poster, poster);
    expect(r.downloads, [r'$a']);
    expect(r.cuts, [r'$a']);
  });

  test('a video with a thumbnail downloads but is cut no frame', () async {
    final r = rig();
    expect(await r.prefetcher.request(video('a', thumbnail: true)).poster, isNull);
    expect(r.downloads, [r'$a']);
    expect(r.cuts, isEmpty);
  });

  test('a stored poster is answered at once, while the video still '
      'downloads for instant play, and is not cut again', () async {
    final r = rig(posters: {r'$a'}, gated: true);
    final claim = r.prefetcher.request(video('a'));
    expect(await claim.poster, poster);
    await pumpEventQueue();
    expect(r.downloads, [r'$a']);
    r.gates[r'$a']!.complete();
    await pumpEventQueue();
    expect(r.cuts, isEmpty);
  });

  test('a stored poster and a setting of never download nothing', () async {
    final r = rig(posters: {r'$a'}, setting: VideoAutoDownload.never);
    expect(await r.prefetcher.request(video('a')).poster, poster);
    expect(r.downloads, isEmpty);
  });

  test('a file on disk is not downloaded again; its poster is cut from it',
      () async {
    final r = rig(files: {r'$a'}, setting: VideoAutoDownload.never);
    expect(await r.prefetcher.request(video('a')).poster, poster);
    expect(r.downloads, isEmpty);
    expect(r.cuts, [r'$a']);
  });

  test('never, and Wi-Fi only on a metered connection, wait for play',
      () async {
    final never = rig(setting: VideoAutoDownload.never);
    expect(await never.prefetcher.request(video('a')).poster, isNull);
    expect(never.downloads, isEmpty);

    final wifi = rig(setting: VideoAutoDownload.wifi, metered: true);
    expect(await wifi.prefetcher.request(video('a')).poster, isNull);
    expect(wifi.downloads, isEmpty);

    final onWifi = rig(setting: VideoAutoDownload.wifi);
    expect(await onWifi.prefetcher.request(video('a')).poster, poster);
  });

  test('downloads one at a time, in the order asked', () async {
    final r = rig(gated: true);
    final first = r.prefetcher.request(video('a'));
    final second = r.prefetcher.request(video('b'));
    await pumpEventQueue();
    expect(r.downloads, [r'$a']);
    r.gates[r'$a']!.complete();
    await first.poster;
    await pumpEventQueue();
    expect(r.downloads, [r'$a', r'$b']);
    r.gates[r'$b']!.complete();
    await second.poster;
  });

  test('a queued video whose claim was let go is never downloaded', () async {
    final r = rig(gated: true);
    final first = r.prefetcher.request(video('a'));
    final second = r.prefetcher.request(video('b'));
    await pumpEventQueue();
    second.cancel();
    r.gates[r'$a']!.complete();
    await first.poster;
    expect(await second.poster, isNull);
    expect(r.downloads, [r'$a']);
  });

  test('two claims on one video share one download, and it is dropped only '
      'when both are let go', () async {
    final r = rig(gated: true);
    final head = r.prefetcher.request(video('a'));
    final b1 = r.prefetcher.request(video('b'));
    final b2 = r.prefetcher.request(video('b'));
    await pumpEventQueue();
    b1.cancel();
    r.gates[r'$a']!.complete();
    await head.poster;
    await pumpEventQueue();
    expect(r.downloads, [r'$a', r'$b']);
    r.gates[r'$b']!.complete();
    expect(await b2.poster, poster);
  });

  test('a failed download is not retried at once', () async {
    final r = rig(failing: {r'$a'});
    expect(await r.prefetcher.request(video('a')).poster, isNull);
    expect(await r.prefetcher.request(video('a')).poster, isNull);
    expect(r.downloads, [r'$a']);
  });
}
