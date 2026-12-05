// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';
import 'dart:collection';
import 'dart:io';

import 'package:fluffychat/config/setting_keys.dart';
import 'package:fluffychat/utils/media_load_watch.dart';
import 'package:fluffychat/utils/network_metering.dart';
import 'package:fluffychat/utils/platform_infos.dart';
import 'package:fluffychat/utils/video_auto_download.dart';
import 'package:fluffychat/utils/video_file_cache.dart';
import 'package:fluffychat/utils/video_poster.dart';
import 'package:flutter/foundation.dart';
import 'package:matrix/matrix.dart';

/// A claim on one video's prefetch. [poster] completes with the video's
/// still, or null when it has none to show (yet). [cancel] lets go of the
/// claim: a download nobody holds a claim on any more is dropped if it has
/// not started.
class VideoPrefetch {
  final Future<Uint8List?> poster;
  final void Function() _release;
  var _released = false;

  VideoPrefetch(this.poster, this._release);

  void cancel() {
    if (_released) return;
    _released = true;
    _release();
  }
}

class _Job {
  final Event event;
  final completer = Completer<Uint8List?>();
  var claims = 0;
  var prepared = false;
  Uint8List? poster;

  _Job(this.event);
}

/// Downloads the videos of the chat being read, one at a time, as their
/// tiles appear, and cuts a still from each video that came without a
/// thumbnail, so the tile shows a real picture and the video plays at once.
/// What is fetched follows [AppSettings.autoDownloadVideos].
///
/// A tile claims its video with [request] when it is built and releases the
/// claim when it is disposed, which is when the chat closes or the tile
/// scrolls far enough away. A download that has begun cannot be stopped (the
/// SDK offers no way to), and finishes into the cache; one still queued is
/// dropped.
class VideoPrefetcher {
  /// How long a video that failed to download is left alone.
  static const retryAfter = Duration(minutes: 5);

  final VideoAutoDownload Function() setting;
  final Future<bool> Function() isMetered;
  final Future<File?> Function(Event event) existingFile;
  final Future<File> Function(Event event) download;
  final Future<Uint8List?> Function(Event event) storedPoster;
  final Future<Uint8List?> Function(Event event, String path) makePoster;

  VideoPrefetcher({
    VideoAutoDownload Function()? setting,
    Future<bool> Function()? isMetered,
    Future<File?> Function(Event event)? existingFile,
    Future<File> Function(Event event)? download,
    Future<Uint8List?> Function(Event event)? storedPoster,
    Future<Uint8List?> Function(Event event, String path)? makePoster,
  }) : setting =
           setting ??
           (() =>
               VideoAutoDownload.parse(AppSettings.autoDownloadVideos.value)),
       isMetered = isMetered ?? NetworkMetering.isMetered,
       existingFile = existingFile ?? VideoFileCache.existing,
       download = download ?? VideoFileCache.fetch,
       storedPoster = storedPoster ?? VideoPoster.stored,
       makePoster = makePoster ?? VideoPoster.fromFile;

  static final shared = VideoPrefetcher();

  /// Whether this platform plays videos from a file it can keep.
  static bool get isSupported => !kIsWeb && PlatformInfos.supportsVideoPlayer;

  final Map<String, _Job> _jobs = {};
  final Queue<_Job> _queue = Queue();
  final Map<String, DateTime> _failedAt = {};
  var _downloading = false;

  /// Claims [event]'s video. The returned [VideoPrefetch.poster] answers
  /// quickly from what is stored, and otherwise when the download and the
  /// still are done.
  VideoPrefetch request(Event event) {
    final job = _jobs[event.eventId] ??= _Job(event);
    job.claims++;
    if (!job.prepared) {
      job.prepared = true;
      unawaited(_prepare(job));
    }
    return VideoPrefetch(job.completer.future, () => _release(job));
  }

  void _release(_Job job) => job.claims--;

  void _finish(_Job job, Uint8List? poster) {
    _jobs.remove(job.event.eventId);
    if (!job.completer.isCompleted) job.completer.complete(poster);
  }

  Future<void> _prepare(_Job job) async {
    final event = job.event;
    try {
      final needsPoster = videoNeedsPoster(event);
      final poster = needsPoster ? await storedPoster(event) : null;
      // A poster already made shows now, whatever becomes of the download.
      if (poster != null && !job.completer.isCompleted) {
        job.poster = poster;
        job.completer.complete(poster);
      }
      final file = await existingFile(event);
      final failedAt = _failedAt[event.eventId];
      if (file == null &&
          failedAt != null &&
          DateTime.now().difference(failedAt) < retryAfter) {
        return _finish(job, poster);
      }
      final plan = planVideoFetch(
        setting: setting(),
        metered: await isMetered(),
        hasFile: file != null,
        needsPoster: needsPoster,
        hasPoster: poster != null,
        size: sentVideoSize(event),
      );
      switch (plan) {
        case VideoFetchPlan.none:
        case VideoFetchPlan.waitForPlay:
          _finish(job, poster);
        case VideoFetchPlan.posterFromFile:
          _finish(job, await makePoster(event, file!.path));
        case VideoFetchPlan.downloadNow:
          _queue.add(job);
          unawaited(_pump());
      }
    } catch (e, s) {
      Logs().d('Unable to plan the download of ${event.eventId}', e, s);
      _finish(job, null);
    }
  }

  Future<void> _pump() async {
    if (_downloading) return;
    _downloading = true;
    try {
      while (_queue.isNotEmpty) {
        final job = _queue.removeFirst();
        if (job.claims <= 0) {
          _finish(job, null);
          continue;
        }
        final event = job.event;
        var poster = job.poster;
        // One that hangs is reported with its step, as the loads shown are.
        final watch = MediaLoadWatch.start('video prefetch ${event.eventId}');
        try {
          final file = await watch.run('video file', () => download(event));
          if (poster == null && videoNeedsPoster(event)) {
            poster = await watch.run(
              'poster',
              () => makePoster(event, file.path),
            );
          }
        } catch (e, s) {
          _failedAt[event.eventId] = DateTime.now();
          Logs().w('Unable to download video ${event.eventId}', e, s);
        } finally {
          watch.finish();
        }
        _finish(job, poster);
      }
    } finally {
      _downloading = false;
    }
  }
}
