// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:fluffychat/utils/download_progress.dart';
import 'package:matrix/matrix.dart';
import 'package:path_provider/path_provider.dart';

/// One file in the video cache, as eviction sees it.
typedef CachedVideo = ({String path, int size, DateTime used});

/// The files to delete so that [files] fit in [maxBytes]: the ones used
/// longest ago first. The file at [keep] stays even when it alone is over
/// the cap.
List<String> videosToEvict(
  List<CachedVideo> files, {
  required int maxBytes,
  String? keep,
}) {
  var total = files.fold<int>(0, (sum, file) => sum + file.size);
  final oldestFirst = [...files]..sort((a, b) => a.used.compareTo(b.used));
  final evict = <String>[];
  for (final file in oldestFirst) {
    if (total <= maxBytes) break;
    if (file.path == keep) continue;
    evict.add(file.path);
    total -= file.size;
  }
  return evict;
}

/// The decrypted video files of this device's chats, in the temporary
/// directory so the system may clear them, named by the video's `mxc://`
/// address so the same video is stored once. Playing a video and the
/// background download both go through it, so a video that downloaded
/// ahead plays at once. It holds at most [maxBytes], the video used longest
/// ago going first.
abstract class VideoFileCache {
  static const maxBytes = 1024 * 1024 * 1024;

  /// Replaces the directory in tests.
  static Directory? debugDirectory;

  static Future<Directory> _directory() async {
    final base = debugDirectory ?? await getTemporaryDirectory();
    final directory = debugDirectory != null
        ? base
        : Directory('${base.path}${Platform.pathSeparator}video_cache');
    await directory.create(recursive: true);
    return directory;
  }

  /// The name [event]'s video is stored under, without a directory.
  static String fileName(Event event) {
    final key = sha256
        .convert(
          utf8.encode(event.attachmentMxcUrl?.toString() ?? event.eventId),
        )
        .toString();
    final dot = event.body.lastIndexOf('.');
    final extension = dot > 0 && event.body.length - dot <= 6
        ? event.body.substring(dot).replaceAll(RegExp(r'[^A-Za-z0-9.]'), '')
        : '.mp4';
    return '$key$extension';
  }

  /// The stored file for [event]'s video, counted as used, or null.
  static Future<File?> existing(Event event) async {
    final file = File(
      '${(await _directory()).path}${Platform.pathSeparator}${fileName(event)}',
    );
    if (!await file.exists()) return null;
    try {
      await file.setLastModified(DateTime.now());
    } on FileSystemException {
      // Only the order of eviction suffers.
    }
    return file;
  }

  static final Map<String, Future<File>> _fetching = {};

  /// Whether a [fetch] of [event]'s video is under way.
  static bool isFetching(Event event) => _fetching.containsKey(event.eventId);

  /// [event]'s video file: the stored one, or one downloaded, decrypted and
  /// stored now. A second call for a video already on its way waits for that
  /// download rather than starting another, so pressing play on a video the
  /// background is fetching does not fetch it twice.
  ///
  /// [onDownloadProgress] hears the bytes received by the download, whichever
  /// call started it and whenever this one joined: the current count at once
  /// if it is under way, then each whole percent, until this call's result
  /// is ready or has failed. A callback that throws does not disturb the
  /// download.
  static Future<File> fetch(
    Event event, {
    void Function(int received)? onDownloadProgress,
  }) {
    final hub = DownloadProgressHub.shared;
    final stopListening = onDownloadProgress == null
        ? null
        : hub.listen(DownloadProgressHub.fetchKey(event), (progress) {
            if (progress != null) onDownloadProgress(progress.received);
          });
    // A block, not an arrow: `whenComplete` waits for a future its callback
    // returns, and `remove` returns this very future.
    final result = _fetching[event.eventId] ??= _fetch(event).whenComplete(() {
      _fetching.remove(event.eventId);
    });
    if (stopListening != null) {
      result.then((_) => stopListening(), onError: (_) => stopListening());
    }
    return result;
  }

  static Future<File> _fetch(Event event) async {
    final stored = await existing(event);
    if (stored != null) return stored;
    final file = await DownloadProgressHub.shared.track(
      DownloadProgressHub.fetchKey(event),
      total: event.infoMap.tryGet<int>('size'),
      body: (report) =>
          event.downloadAndDecryptAttachment(onDownloadProgress: report),
    );
    return store(event, file.bytes);
  }

  /// Stores [bytes] as [event]'s video and evicts what no longer fits.
  static Future<File> store(Event event, Uint8List bytes) async {
    final directory = await _directory();
    final path = '${directory.path}${Platform.pathSeparator}${fileName(event)}';
    // Written beside the name and renamed, so a player never opens half a
    // video.
    final partial = File('$path.part');
    await partial.writeAsBytes(bytes, flush: true);
    final file = await partial.rename(path);
    await _evict(directory, keep: path);
    return file;
  }

  static Future<void> _evict(
    Directory directory, {
    required String keep,
  }) async {
    try {
      final files = <CachedVideo>[];
      await for (final entity in directory.list()) {
        if (entity is! File || entity.path.endsWith('.part')) continue;
        final stat = await entity.stat();
        files.add((path: entity.path, size: stat.size, used: stat.modified));
      }
      for (final path in videosToEvict(files, maxBytes: maxBytes, keep: keep)) {
        await File(path).delete();
      }
    } on FileSystemException catch (e) {
      Logs().d('Unable to trim the video cache', e);
    }
  }
}
