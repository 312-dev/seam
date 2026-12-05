// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:io';

import 'package:fluffychat/utils/platform_infos.dart';
import 'package:fluffychat/utils/video_poster.dart';
import 'package:fluffychat/widgets/mxc_image.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:matrix/matrix.dart';

import 'message_search/search_test_client.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('meanLuma', () {
    test('is 0 for black and 255 for white', () {
      expect(meanLuma(Uint8List.fromList([0, 0, 0, 255, 0, 0, 0, 255])), 0);
      expect(
        meanLuma(Uint8List.fromList([255, 255, 255, 255])),
        closeTo(255, 0.01),
      );
      expect(meanLuma(Uint8List(0)), 0);
    });
  });

  group('pickPosterFrame', () {
    final black = Uint8List.fromList([0]);
    final lit = Uint8List.fromList([1]);
    final lit2 = Uint8List.fromList([2]);

    Future<bool> isBlack(Uint8List frame) async => frame[0] == 0;

    test('takes the frame one second in', () async {
      final asked = <int>[];
      final frame = await pickPosterFrame(
        grab: (position) async {
          asked.add(position);
          return lit;
        },
        isBlack: isBlack,
      );
      expect(frame, lit);
      expect(asked, [1000]);
    });

    test('moves on past a black frame', () async {
      final frames = {1000: black, 3000: lit2, 0: lit};
      final frame = await pickPosterFrame(
        grab: (position) async => frames[position],
        isBlack: isBlack,
      );
      expect(frame, lit2);
    });

    test('is null when every frame it could read is black, so the video '
        'shows its placeholder rather than a black still', () async {
      final frame = await pickPosterFrame(
        grab: (position) async => position == 1000 ? null : black,
        isBlack: isBlack,
      );
      expect(frame, isNull);
    });

    test('is null when no frame can be read', () async {
      expect(
        await pickPosterFrame(grab: (_) async => null, isBlack: isBlack),
        isNull,
      );
    });
  });

  group('VideoPoster', () {
    late Directory directory;
    late Event event;
    var extractions = 0;

    setUp(() async {
      directory = await Directory.systemTemp.createTemp('video_poster_test');
      VideoPoster.debugDirectory = directory;
      extractions = 0;
      VideoPoster.debugExtract = (path) async {
        extractions++;
        return Uint8List.fromList([9, 9, 9]);
      };
      final client = await createSearchTestClient();
      event = Event(
        content: {
          'msgtype': MessageTypes.Video,
          'body': 'clip.mp4',
          'url': 'mxc://example.org/posterclip',
        },
        type: EventTypes.Message,
        eventId: r'$posterclip',
        senderId: client.userID!,
        originServerTs: DateTime(2026, 11, 29),
        room: client.rooms.firstWhere((room) => !room.isSpace),
      );
    });

    tearDown(() async {
      VideoPoster.debugDirectory = null;
      VideoPoster.debugExtract = null;
      MxcImage.clearCache(event.room.id);
      await directory.delete(recursive: true);
    });

    test('a miss is null everywhere', () async {
      expect(VideoPoster.cached(event), isNull);
      expect(await VideoPoster.stored(event), isNull);
      expect(extractions, 0);
    });

    test('a poster cut from a file is then a hit in the media cache and on '
        'disk', () async {
      final made = await VideoPoster.fromFile(event, '/video.mp4');
      expect(made, [9, 9, 9]);
      expect(VideoPoster.cached(event), [9, 9, 9]);

      // Gone from memory, it comes back from disk without a new cut.
      MxcImage.clearCache(event.room.id);
      expect(VideoPoster.cached(event), isNull);
      expect(await VideoPoster.stored(event), [9, 9, 9]);
      expect(VideoPoster.cached(event), [9, 9, 9]);
      expect(extractions, 1);
    });

    test('a black still kept before is not shown: the video shows its '
        'placeholder instead', () async {
      final black = Uint8List.fromList(
        img.encodeJpg(img.Image(width: 64, height: 36)),
      );
      VideoPoster.debugExtract = (_) async => black;
      await VideoPoster.fromFile(event, '/video.mp4');
      MxcImage.clearCache(event.room.id);
      expect(await VideoPoster.stored(event), isNull);
    });

    test('a file that gives no frame leaves nothing stored', () async {
      VideoPoster.debugExtract = (_) async => null;
      expect(await VideoPoster.fromFile(event, '/video.mp4'), isNull);
      expect(await VideoPoster.stored(event), isNull);
    });
  });

  group('on macOS', () {
    const channel = MethodChannel('chat.fluffy.fluffychat/video_poster');
    final calls = <Object?>[];

    setUp(() {
      PlatformInfos.debugOperatingSystem = 'macos';
      calls.clear();
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            calls.add('${call.method} ${call.arguments}');
            final args = call.arguments as Map<Object?, Object?>;
            // A clip with no frame at one second (too short), one at three.
            return args['positionMs'] == 1000
                ? throw PlatformException(code: 'no_frame')
                : Uint8List.fromList([7, 7, 7]);
          });
    });

    tearDown(() {
      PlatformInfos.debugOperatingSystem = null;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, null);
    });

    test('posters are made, by AVFoundation through the runner', () async {
      expect(VideoPoster.isSupported, isTrue);
      expect(await VideoPoster.forFile('/clips/mac.mov'), [7, 7, 7]);
      expect(calls, [
        'frame {path: /clips/mac.mov, positionMs: 1000}',
        'frame {path: /clips/mac.mov, positionMs: 3000}',
      ]);
      expect(VideoPoster.peek('/clips/mac.mov'), [7, 7, 7]);
    });
  });
}
