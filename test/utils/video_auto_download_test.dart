// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:fluffychat/utils/video_auto_download.dart';
import 'package:flutter_test/flutter_test.dart';

VideoFetchPlan plan({
  VideoAutoDownload setting = VideoAutoDownload.always,
  bool metered = false,
  bool hasFile = false,
  bool needsPoster = true,
  bool hasPoster = false,
  int? size = 5000000,
}) => planVideoFetch(
  setting: setting,
  metered: metered,
  hasFile: hasFile,
  needsPoster: needsPoster,
  hasPoster: hasPoster,
  size: size,
);

void main() {
  group('the setting', () {
    test('defaults to always and reads its names', () {
      expect(VideoAutoDownload.parse(null), VideoAutoDownload.always);
      expect(VideoAutoDownload.parse('junk'), VideoAutoDownload.always);
      expect(VideoAutoDownload.parse('wifi'), VideoAutoDownload.wifi);
      expect(VideoAutoDownload.parse('never'), VideoAutoDownload.never);
    });
  });

  group('planVideoFetch', () {
    test('always downloads on Wi-Fi and on mobile data, whatever the size', () {
      expect(plan(), VideoFetchPlan.downloadNow);
      expect(plan(metered: true), VideoFetchPlan.downloadNow);
      expect(plan(size: 180 * 1024 * 1024), VideoFetchPlan.downloadNow);
      expect(plan(size: null), VideoFetchPlan.downloadNow);
    });

    test('Wi-Fi only downloads on an unmetered connection and waits on a '
        'metered one', () {
      expect(plan(setting: VideoAutoDownload.wifi), VideoFetchPlan.downloadNow);
      expect(
        plan(setting: VideoAutoDownload.wifi, metered: true),
        VideoFetchPlan.waitForPlay,
      );
    });

    test('never waits for play', () {
      expect(
        plan(setting: VideoAutoDownload.never),
        VideoFetchPlan.waitForPlay,
      );
    });

    test('a video past the memory ceiling waits for play', () {
      expect(
        plan(size: maxAutoDownloadBytes + 1),
        VideoFetchPlan.waitForPlay,
      );
    });

    test('a file already on disk is not downloaded, even when the setting '
        'forbids it; its missing poster is cut from it', () {
      expect(
        plan(hasFile: true, setting: VideoAutoDownload.never),
        VideoFetchPlan.posterFromFile,
      );
      expect(plan(hasFile: true, hasPoster: true), VideoFetchPlan.none);
      expect(plan(hasFile: true, needsPoster: false), VideoFetchPlan.none);
    });

    test('a video with a thumbnail still downloads, for instant play', () {
      expect(plan(needsPoster: false), VideoFetchPlan.downloadNow);
    });
  });
}
