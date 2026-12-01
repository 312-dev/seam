// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:matrix/matrix.dart';

/// The user's choice of when the videos of an open chat download in the
/// background (Settings > Chat), so a poster frame and instant playback are
/// ready before anyone presses play.
enum VideoAutoDownload {
  always,
  wifi,
  never;

  static VideoAutoDownload parse(String? value) =>
      VideoAutoDownload.values.asNameMap()[value] ?? VideoAutoDownload.always;
}

/// What to do about one video's file and poster.
enum VideoFetchPlan {
  /// Nothing: the file and what it makes are there, or the video needs
  /// neither.
  none,

  /// The file is already on disk; only the poster frame is missing, and
  /// cutting it needs no network.
  posterFromFile,

  /// Download the file now, then cut the poster from it.
  downloadNow,

  /// Leave it until the user plays the video: the setting forbids a
  /// download here, or the file is too big to hold in memory.
  waitForPlay,
}

/// The largest video that is downloaded without being played. The SDK reads
/// a whole attachment into memory to decrypt it, so past this a background
/// download risks the app being killed; a bigger video downloads when played,
/// as before.
const maxAutoDownloadBytes = 250 * 1024 * 1024;

/// Whether [event]'s video has no thumbnail of its own, so its still has to
/// be cut from the file. A tiny preview in the bridge's debug data does not
/// count: it is a blur once scaled up.
bool videoNeedsPoster(Event event) => !event.hasThumbnail;

/// The plan for a video, given the setting, the connection, and what is
/// already stored.
VideoFetchPlan planVideoFetch({
  required VideoAutoDownload setting,
  required bool metered,
  required bool hasFile,
  required bool needsPoster,
  required bool hasPoster,
  int? size,
}) {
  final posterMissing = needsPoster && !hasPoster;
  if (hasFile) {
    return posterMissing ? VideoFetchPlan.posterFromFile : VideoFetchPlan.none;
  }
  if (setting == VideoAutoDownload.never ||
      (setting == VideoAutoDownload.wifi && metered) ||
      (size != null && size > maxAutoDownloadBytes)) {
    return VideoFetchPlan.waitForPlay;
  }
  return VideoFetchPlan.downloadNow;
}

/// The size [event]'s info states for its video, in bytes.
int? sentVideoSize(Event event) => event.infoMap.tryGet<int>('size');
