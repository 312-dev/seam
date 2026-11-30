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
}
