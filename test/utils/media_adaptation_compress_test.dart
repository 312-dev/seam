// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:typed_data';

import 'package:fluffychat/utils/media_adaptation.dart';
import 'package:fluffychat/utils/room_features.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:matrix/matrix.dart';

import 'fake_media_compressor.dart';

/// A room taking mp4 video and jpeg or gif images up to 1000 bytes.
final _limited = RoomFeatures.fromJson({
  'file': {
    'm.video': {
      'mime_types': {'video/mp4': 2},
      'max_size': 1000000,
    },
    'm.image': {
      'mime_types': {'image/jpeg': 2, 'image/gif': 2},
      'max_size': 1000000,
    },
    'm.file': {
      'mime_types': {'*/*': 2},
      'max_size': 1000000,
    },
  },
});

MatrixVideoFile _video(int size, {int? duration = 10000}) => MatrixVideoFile(
  bytes: Uint8List(size),
  name: 'clip.mp4',
  mimeType: 'video/mp4',
  width: 1920,
  height: 1080,
  duration: duration,
);

void main() {
  group('compression when a file is over the limit', () {
    test('a video over the limit is compressed and sent', () async {
      final compressor = FakeMediaCompressor(videoSizes: [900000]);
      var started = 0;
      final progress = <double>[];
      final adapted = await adaptMediaForRoom(
        features: _limited,
        file: _video(5000000),
        compressor: compressor,
        onCompressionStart: () => started++,
        onCompressionProgress: progress.add,
      );
      expect(compressor.videoRequests, hasLength(1));
      expect(adapted.file.bytes.length, 900000);
      expect(adapted.file, isA<MatrixVideoFile>());
      expect(started, 1);
      expect(progress, isNotEmpty);
      expect(progress.last, 1.0);
      for (var i = 1; i < progress.length; i++) {
        expect(progress[i], greaterThanOrEqualTo(progress[i - 1]));
      }
    });

    test('the plan handed to the compressor fits the limit', () async {
      final compressor = FakeMediaCompressor(videoSizes: [900000]);
      await adaptMediaForRoom(
        features: _limited,
        file: _video(5000000, duration: 10000),
        compressor: compressor,
      );
      final request = compressor.videoRequests.single;
      final bytes =
          (request.plan.videoBitrate + request.plan.audioBitrate) * 10 / 8;
      expect(bytes, lessThanOrEqualTo(1000000 * 0.92 + 1));
    });

    test('a video under the limit is left untouched', () async {
      final compressor = FakeMediaCompressor();
      final file = _video(900000);
      final adapted = await adaptMediaForRoom(
        features: _limited,
        file: file,
        compressor: compressor,
      );
      expect(adapted.file, same(file));
      expect(compressor.videoRequests, isEmpty);
    });

    test('a video at exactly the limit is left untouched', () async {
      final compressor = FakeMediaCompressor();
      await adaptMediaForRoom(
        features: _limited,
        file: _video(1000000),
        compressor: compressor,
      );
      expect(compressor.videoRequests, isEmpty);
    });

    test('a room with no limit gets the file untouched', () async {
      final compressor = FakeMediaCompressor();
      final file = _video(50 * 1024 * 1024);
      final adapted = await adaptMediaForRoom(
        features: RoomFeatures.unrestricted,
        file: file,
        compressor: compressor,
      );
      expect(adapted.file, same(file));
      expect(compressor.videoRequests, isEmpty);

      final noMax = RoomFeatures.fromJson({
        'file': {
          'm.video': {
            'mime_types': {'video/mp4': 2},
          },
        },
      });
      final again = await adaptMediaForRoom(
        features: noMax,
        file: file,
        compressor: compressor,
      );
      expect(again.file, same(file));
      expect(compressor.videoRequests, isEmpty);
    });

    test('without a compressor the rejection stays', () async {
      await expectLater(
        adaptMediaForRoom(features: _limited, file: _video(5000000)),
        throwsA(isA<FileTooBigForChatException>()),
      );
    });

    test('a compressor that cannot run keeps the rejection', () async {
      final compressor = FakeMediaCompressor(supportsVideoCompression: false);
      var started = 0;
      await expectLater(
        adaptMediaForRoom(
          features: _limited,
          file: _video(5000000),
          compressor: compressor,
          onCompressionStart: () => started++,
        ),
        throwsA(isA<FileTooBigForChatException>()),
      );
      expect(compressor.videoRequests, isEmpty);
      expect(started, 0);
    });

    test('a failed compression keeps the rejection', () async {
      await expectLater(
        adaptMediaForRoom(
          features: _limited,
          file: _video(5000000),
          compressor: FakeMediaCompressor(fails: true),
        ),
        throwsA(
          isA<FileTooBigForChatException>()
              .having((e) => e.size, 'size', 5000000)
              .having((e) => e.maxSize, 'maxSize', 1000000),
        ),
      );
    });

    test('a video too long to fit is refused without compressing', () async {
      final compressor = FakeMediaCompressor();
      await expectLater(
        adaptMediaForRoom(
          features: _limited,
          file: _video(5000000, duration: 3600 * 1000),
          compressor: compressor,
        ),
        throwsA(isA<FileTooBigForChatException>()),
      );
      expect(compressor.videoRequests, isEmpty);
    });

    test('a result still over the limit gets one more pass', () async {
      final compressor = FakeMediaCompressor(videoSizes: [1100000, 800000]);
      final adapted = await adaptMediaForRoom(
        features: _limited,
        file: _video(5000000, duration: 10000),
        compressor: compressor,
      );
      expect(compressor.videoRequests, hasLength(2));
      expect(
        compressor.videoRequests[1].plan.videoBitrate,
        lessThan(compressor.videoRequests[0].plan.videoBitrate),
      );
      expect(adapted.file.bytes.length, 800000);
    });

    test('a second miss is refused, after two passes only', () async {
      final compressor = FakeMediaCompressor(videoSizes: [1100000, 1050000]);
      await expectLater(
        adaptMediaForRoom(
          features: _limited,
          file: _video(5000000, duration: 10000),
          compressor: compressor,
        ),
        throwsA(isA<FileTooBigForChatException>()),
      );
      expect(compressor.videoRequests, hasLength(2));
    });

    test('a video without a duration is probed for one', () async {
      final compressor = FakeMediaCompressor(videoSizes: [900000]);
      await adaptMediaForRoom(
        features: _limited,
        file: _video(5000000, duration: null),
        compressor: compressor,
      );
      // The fake probe answers 20 s.
      expect(compressor.videoRequests.single.durationMs, 20000);
    });

    test('an image or GIF over the limit is compressed', () async {
      final compressor = FakeMediaCompressor(imageSize: 500000);
      for (final mime in ['image/jpeg', 'image/gif']) {
        final adapted = await adaptMediaForRoom(
          features: _limited,
          file: MatrixImageFile(
            bytes: Uint8List(4000000),
            name: 'a.${mime.split('/').last}',
            mimeType: mime,
          ),
          compressor: compressor,
        );
        expect(adapted.file.bytes.length, 500000);
      }
      expect(compressor.imageRequests, hasLength(2));
      expect(
        compressor.imageRequests.first.maxBytes,
        lessThanOrEqualTo(1000000),
      );
      expect(compressor.videoRequests, isEmpty);
    });

    test('an image under the limit is untouched', () async {
      final compressor = FakeMediaCompressor();
      await adaptMediaForRoom(
        features: _limited,
        file: MatrixImageFile(
          bytes: Uint8List(400000),
          name: 'a.jpg',
          mimeType: 'image/jpeg',
        ),
        compressor: compressor,
      );
      expect(compressor.imageRequests, isEmpty);
    });

    test('a compressed file the room does not take is refused', () async {
      final room = RoomFeatures.fromJson({
        'file': {
          'm.video': {
            'mime_types': {'video/webm': 2, 'video/quicktime': 2},
            'max_size': 1000000,
          },
        },
      });
      await expectLater(
        adaptMediaForRoom(
          features: room,
          file: MatrixVideoFile(
            bytes: Uint8List(5000000),
            name: 'a.mov',
            mimeType: 'video/quicktime',
            duration: 10000,
            width: 640,
            height: 480,
          ),
          compressor: FakeMediaCompressor(videoSizes: [900000]),
        ),
        throwsA(isA<FileTooBigForChatException>()),
      );
    });

    test('a file sent as a file is not compressed', () async {
      final room = RoomFeatures.fromJson({
        'file': {
          'm.video': {
            'mime_types': {'video/webm': 2},
          },
          'm.file': {
            'mime_types': {'*/*': 2},
            'max_size': 1000000,
          },
        },
      });
      final compressor = FakeMediaCompressor();
      await expectLater(
        adaptMediaForRoom(
          features: room,
          file: _video(5000000),
          compressor: compressor,
        ),
        throwsA(isA<FileTooBigForChatException>()),
      );
      expect(compressor.videoRequests, isEmpty);
    });
  });
}
