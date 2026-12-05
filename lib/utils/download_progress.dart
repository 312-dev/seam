// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/foundation.dart';
import 'package:matrix/matrix.dart';

/// How far one download has got: [received] bytes of [total], when the total
/// is known.
@immutable
class DownloadProgress {
  final int received;
  final int? total;

  const DownloadProgress(this.received, this.total);

  /// The share done, from 0 to 1, or null while the total is unknown, which
  /// shows as an indeterminate ring.
  double? get fraction {
    final total = this.total;
    if (total == null || total <= 0) return null;
    return (received / total).clamp(0.0, 1.0);
  }

  /// The whole percent the ring shows. Progress is passed on only when this
  /// changes, so a download of thousands of chunks wakes its listeners about
  /// a hundred times.
  int? get percent {
    final fraction = this.fraction;
    return fraction == null ? null : (fraction * 100).floor();
  }

  @override
  bool operator ==(Object other) =>
      other is DownloadProgress &&
      other.received == received &&
      other.total == total;

  @override
  int get hashCode => Object.hash(received, total);
}

/// Who is downloading what, so every control that offers the same download
/// shows the same progress, whether it started the download or came along
/// later.
///
/// A download is registered under a key with [track], which hands its body a
/// function to report the bytes received. [listen] hears the current progress
/// at once and each change after, as a whole percent, until its returned
/// function is called; a null progress means no download is running. Keys
/// are free-form: [saveKey] names a user's save of an event's file, and
/// [fetchKey] the download that plays it, so a ring on a save button does not
/// light up for a background fetch the user never asked for.
class DownloadProgressHub {
  static final shared = DownloadProgressHub();

  final Map<String, _Download> _active = {};
  final Map<String, Set<void Function(DownloadProgress?)>> _listeners = {};

  /// The key of the download that plays [event]'s file.
  static String fetchKey(Event event) => 'fetch:${event.eventId}';

  /// The key of a save of [event]'s file.
  static String saveKey(Event event) => 'save:${event.eventId}';

  /// Whether a download is running under [key].
  bool isActive(String key) => _active.containsKey(key);

  /// The progress of the download under [key], or null when none runs.
  DownloadProgress? progressOf(String key) => _active[key]?.progress;

  /// Runs [body], which downloads and reports the bytes received through the
  /// function it is given, as a download under [key]. [total] is the file's
  /// size in bytes when it is known. Listeners hear it begin, advance and
  /// end, and a download that fails ends the same way before the error
  /// reaches the caller.
  ///
  /// Two downloads under one key at once is possible (a save while the video
  /// plays from the same bytes); the listeners then follow the one that is
  /// furthest on.
  Future<T> track<T>(
    String key, {
    required int? total,
    required Future<T> Function(void Function(int received) report) body,
  }) async {
    final download = _Download(DownloadProgress(0, total));
    final entry = _active.putIfAbsent(key, () => download);
    entry.runs++;
    if (identical(entry, download)) _notify(key, entry.progress);
    void report(int received) {
      final next = DownloadProgress(
        received > entry.progress.received ? received : entry.progress.received,
        total ?? entry.progress.total,
      );
      final changed = next.percent != entry.progress.percent;
      entry.progress = next;
      if (changed) _notify(key, next);
    }

    try {
      return await body(report);
    } finally {
      if (--entry.runs == 0) {
        _active.remove(key);
        _notify(key, null);
      }
    }
  }

  /// Calls [onProgress] with the progress under [key] now, if a download
  /// runs, and on every change after, including its end (null). Returns the
  /// function that stops the calls; the caller owns calling it. A listener
  /// that throws is logged and does not stop the download or the other
  /// listeners.
  VoidCallback listen(String key, void Function(DownloadProgress?) onProgress) {
    (_listeners[key] ??= {}).add(onProgress);
    final current = _active[key]?.progress;
    if (current != null) _call(onProgress, current);
    return () {
      final listeners = _listeners[key];
      if (listeners == null) return;
      listeners.remove(onProgress);
      if (listeners.isEmpty) _listeners.remove(key);
    };
  }

  /// How many listeners hear [key], for tests of cleanup.
  @visibleForTesting
  int listenerCount(String key) => _listeners[key]?.length ?? 0;

  void _notify(String key, DownloadProgress? progress) {
    final listeners = _listeners[key];
    if (listeners == null) return;
    // A copy, since a listener may stop listening as it is called.
    for (final listener in [...listeners]) {
      if (listeners.contains(listener)) _call(listener, progress);
    }
  }

  void _call(
    void Function(DownloadProgress?) listener,
    DownloadProgress? progress,
  ) {
    try {
      listener(progress);
    } catch (e, s) {
      Logs().d('A download progress listener threw', e, s);
    }
  }
}

class _Download {
  DownloadProgress progress;
  int runs = 0;

  _Download(this.progress);
}
