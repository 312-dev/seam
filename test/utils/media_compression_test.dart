// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:fluffychat/utils/media_compression.dart';
import 'package:flutter_test/flutter_test.dart';

const _mib = 1024 * 1024;

void main() {
  group('planVideoCompression', () {
    final budget = (100 * _mib * compressionBudgetFraction).floor();

    test('aims at 92 percent of the limit, audio at 96 kbps', () {
      expect(compressionBudgetFraction, 0.92);
      expect(compressionAudioBitrate, 96000);
    });

    test('a 2:41 1080p clip for a 100 MiB limit keeps 1080p', () {
      final plan = planVideoCompression(
        maxBytes: 100 * _mib,
        durationMs: 161000,
        width: 1920,
        height: 1080,
      )!;
      // budget * 8 bits over 161 s, less the audio.
      expect(plan.videoBitrate, closeTo(budget * 8 / 161 - 96000, 1));
      expect(plan.audioBitrate, 96000);
      expect((plan.width, plan.height), (1920, 1080));
      expect(plan.scaled, isFalse);
    });

    test('the planned size stays under the budget', () {
      for (final seconds in [30, 161, 600, 1200]) {
        final plan = planVideoCompression(
          maxBytes: 100 * _mib,
          durationMs: seconds * 1000,
          width: 1920,
          height: 1080,
        )!;
        final bytes = (plan.videoBitrate + plan.audioBitrate) * seconds / 8;
        expect(bytes, lessThanOrEqualTo(budget + 1));
      }
    });

    test('a long clip drops to 720p, then lower, keeping its shape', () {
      final p720 = planVideoCompression(
        maxBytes: 100 * _mib,
        durationMs: 600000,
        width: 3840,
        height: 2160,
      )!;
      // 1.2 Mbps: 1080p needs about 2.5, 720p about 1.1.
      expect(p720.height, 720);
      expect(p720.width, 1280);
      expect(p720.scaled, isTrue);

      final p360 = planVideoCompression(
        maxBytes: 100 * _mib,
        durationMs: 1800000,
        width: 1920,
        height: 1080,
      )!;
      expect((p360.width, p360.height), (640, 360));
    });

    test('a portrait clip scales by its short side', () {
      final plan = planVideoCompression(
        maxBytes: 100 * _mib,
        durationMs: 600000,
        width: 1080,
        height: 1920,
      )!;
      expect((plan.width, plan.height), (720, 1280));
    });

    test('never upscales and keeps even dimensions', () {
      final small = planVideoCompression(
        maxBytes: 100 * _mib,
        durationMs: 60000,
        width: 640,
        height: 480,
      )!;
      expect((small.width, small.height), (640, 480));
      expect(small.scaled, isFalse);

      final odd = planVideoCompression(
        maxBytes: 100 * _mib,
        durationMs: 600000,
        width: 1919,
        height: 1079,
      )!;
      expect(odd.width.isEven, isTrue);
      expect(odd.height.isEven, isTrue);
      expect(odd.height, 720);
    });

    test('a clip too long to fit at any resolution has no plan', () {
      expect(
        planVideoCompression(
          maxBytes: 100 * _mib,
          durationMs: 2 * 3600 * 1000,
          width: 1920,
          height: 1080,
        ),
        isNull,
      );
    });

    test('no duration or size to work from gives no plan', () {
      expect(
        planVideoCompression(
          maxBytes: 100 * _mib,
          durationMs: 0,
          width: 1920,
          height: 1080,
        ),
        isNull,
      );
      expect(
        planVideoCompression(
          maxBytes: 100 * _mib,
          durationMs: 1000,
          width: 0,
          height: 0,
        ),
        isNull,
      );
    });
  });

  group('planVideoRetry', () {
    test('lowers the bitrate in proportion to the overshoot', () {
      final first = planVideoCompression(
        maxBytes: 100 * _mib,
        durationMs: 161000,
        width: 1920,
        height: 1080,
      )!;
      const budget = 100 * _mib * compressionBudgetFraction;
      final retry = planVideoRetry(
        first,
        resultBytes: (100.5 * _mib).floor(),
        maxBytes: 100 * _mib,
        durationMs: 161000,
        sourceWidth: 1920,
        sourceHeight: 1080,
      )!;
      expect(retry.videoBitrate, lessThan(first.videoBitrate));
      expect(
        retry.videoBitrate,
        lessThanOrEqualTo(
          (first.videoBitrate * budget / (100.5 * _mib)).floor(),
        ),
      );
    });

    test('is null when the bitrate would fall below the floor', () {
      final first = planVideoCompression(
        maxBytes: 100 * _mib,
        durationMs: 1800000,
        width: 1920,
        height: 1080,
      )!;
      expect(
        planVideoRetry(
          first,
          resultBytes: 100000 * _mib,
          maxBytes: 100 * _mib,
          durationMs: 1800000,
          sourceWidth: 1920,
          sourceHeight: 1080,
        ),
        isNull,
      );
    });
  });

  group('a video that has to be compressed is capped at 1080p and 30 fps', () {
    final budget = (100 * _mib * compressionBudgetFraction).floor();

    VideoCompressionPlan plan({
      required int width,
      required int height,
      required double fps,
      required int seconds,
      int maxBytes = 100 * _mib,
    }) => planVideoCompression(
      maxBytes: maxBytes,
      durationMs: seconds * 1000,
      width: width,
      height: height,
      sourceFps: fps,
    )!;

    test('a 4K 60 fps portrait clip of 47 s becomes 1080x1920 at 30', () {
      final p = plan(width: 2160, height: 3840, fps: 59.68, seconds: 47);
      expect((p.width, p.height), (1080, 1920));
      expect(p.fps, 30);
      expect(p.scaled, isTrue);
      // The 100 MiB budget would allow 16 Mbps; a 1080p30 picture needs
      // no more than the ceiling.
      expect(p.videoBitrate, lessThanOrEqualTo(maxVideoBitrate1080p30));
      final bytes = (p.videoBitrate + p.audioBitrate) * 47 / 8;
      expect(bytes, lessThanOrEqualTo(budget));
    });

    test('a landscape 4K 60 fps clip becomes 1920x1080 at 30', () {
      final p = plan(width: 3840, height: 2160, fps: 60, seconds: 47);
      expect((p.width, p.height), (1920, 1080));
      expect(p.fps, 30);
    });

    test('a very wide frame keeps its longest side under 1920', () {
      final p = plan(width: 3840, height: 1920, fps: 30, seconds: 47);
      expect(p.width, lessThanOrEqualTo(1920));
      expect(p.height, lessThanOrEqualTo(1080));
      expect(p.width / p.height, closeTo(2, 0.02));
    });

    test('a 720p 30 fps clip over the limit keeps 720p30', () {
      final p = plan(
        width: 1280,
        height: 720,
        fps: 30,
        seconds: 60,
        maxBytes: 20 * _mib,
      );
      expect((p.width, p.height), (1280, 720));
      expect(p.fps, 30);
      expect(p.scaled, isFalse);
    });

    test('a 1080p 24 fps clip keeps 24', () {
      final p = plan(width: 1920, height: 1080, fps: 24, seconds: 120);
      expect(p.fps, 24);
      expect((p.width, p.height), (1920, 1080));
    });

    test('an unknown source rate is capped at 30 all the same', () {
      final p = planVideoCompression(
        maxBytes: 100 * _mib,
        durationMs: 47000,
        width: 3840,
        height: 2160,
      )!;
      expect(p.fps, 30);
    });

    test('a short clip is not given the whole budget', () {
      final p = plan(width: 1920, height: 1080, fps: 30, seconds: 20);
      // 100 MiB over 20 s would be 40 Mbps.
      expect(p.videoBitrate, lessThanOrEqualTo(maxVideoBitrate1080p30));
      expect(p.videoBitrate, greaterThan(7000000));
    });

    test('the ceiling follows the pixels and the frame rate', () {
      final p24 = plan(width: 1920, height: 1080, fps: 24, seconds: 20);
      final p720 = plan(width: 1280, height: 720, fps: 30, seconds: 20);
      expect(p24.videoBitrate, closeTo(maxVideoBitrate1080p30 * 24 / 30, 1000));
      expect(
        p720.videoBitrate,
        closeTo(maxVideoBitrate1080p30 * (1280 * 720) / (1920 * 1080), 1000),
      );
    });

    test('a retry keeps the cap and lowers the bitrate', () {
      final first = plan(width: 2160, height: 3840, fps: 60, seconds: 47);
      final retry = planVideoRetry(
        first,
        resultBytes: 120 * _mib,
        maxBytes: 100 * _mib,
        durationMs: 47000,
        sourceWidth: 2160,
        sourceHeight: 3840,
      )!;
      expect((retry.width, retry.height), (1080, 1920));
      expect(retry.fps, 30);
      expect(retry.videoBitrate, lessThan(first.videoBitrate));
    });
  });
}
