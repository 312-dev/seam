// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:matrix/matrix.dart';

/// Watches the loads of pictures and videos, from asking for the file to the
/// first decoded frame, and warns in the log while any has waited longer
/// than [patience]: one line every [patience] with the oldest load, the step
/// it waits in and for how long, and how many loads wait in each step.
///
/// Warnings print in release builds, and on Android LogcatMirror copies them
/// to logcat under the tag "Seam", so a load that never finishes names its
/// step without a debugger attached.
///
/// The steps `Event.downloadAndDecryptAttachment` takes inside the SDK are
/// seen through the zone a load runs its steps in ([run]): the app's HTTP
/// client ([MediaLoadHttpClient]), the refresh of an expired token before a
/// media request (`MediaAuthHttpClient`) and decryption mark them with
/// [during]. A load inside the SDK that is in none of them is reading or
/// writing the SDK's file cache or working out the media address.
class MediaLoadWatch {
  MediaLoadWatch._(this.what);

  /// How long a load may take before it is reported.
  static const patience = Duration(seconds: 10);

  /// What is loaded, for the log: an event ID or `mxc://` address and
  /// whether it is a thumbnail.
  final String what;

  final DateTime _started = now();

  Duration get _age => now().difference(_started);

  /// The steps under way, outermost first.
  final _steps = <String>['starting'];

  /// The inner step that finished last, if any.
  String? _after;

  /// The time, which tests replace with their own clock's.
  @visibleForTesting
  static DateTime Function() now = DateTime.now;

  /// Makes the timer that wakes the report. The test run swaps in one that
  /// never fires (test/flutter_test_config.dart), so a load a test leaves
  /// running leaves no timer behind; this watch's own tests use real ones.
  @visibleForTesting
  static Timer Function(Duration, void Function()) makeTimer = Timer.new;

  static final _open = <MediaLoadWatch>{};
  static Timer? _timer;
  static const _zoneKey = #mediaLoadWatch;

  /// The load whose step is running in this zone, if any.
  static MediaLoadWatch? get current =>
      Zone.current[_zoneKey] as MediaLoadWatch?;

  /// The loads not finished yet, for tests.
  @visibleForTesting
  static int get openCount => _open.length;

  /// Forgets every load, for tests.
  @visibleForTesting
  static void reset() {
    _open.clear();
    _timer?.cancel();
    _timer = null;
    now = DateTime.now;
  }

  /// Starts watching a load of [what].
  static MediaLoadWatch start(String what) {
    final watch = MediaLoadWatch._(what);
    _open.add(watch);
    _timer ??= makeTimer(patience, _report);
    return watch;
  }

  /// The step this load is in, as the log names it.
  String get step {
    final after = _after;
    return after == null ? _steps.last : '${_steps.last} (after $after)';
  }

  /// Sets the step this load is in, outside any [run].
  set step(String value) {
    _steps
      ..clear()
      ..add(value);
    _after = null;
  }

  /// Runs [action] as this load's [step], in a zone where [during] marks the
  /// steps taken inside it.
  Future<T> run<T>(String step, Future<T> Function() action) {
    this.step = step;
    return runZoned(action, zoneValues: {_zoneKey: this});
  }

  /// Runs [action] as [step] of the load this zone runs for, if any.
  static Future<T> during<T>(String step, Future<T> Function() action) async {
    final watch = current;
    if (watch == null) return action();
    watch._enter(step);
    try {
      return await action();
    } finally {
      watch._leave(step);
    }
  }

  void _enter(String step) {
    _steps.add(step);
    _after = null;
  }

  void _leave(String step) {
    final index = _steps.lastIndexOf(step);
    if (index > 0) _steps.removeRange(index, _steps.length);
    _after = step;
  }

  /// Stops watching: the load has its first frame, failed or is no longer
  /// wanted.
  void finish() {
    if (!_open.remove(this)) return;
    if (_open.isEmpty) {
      _timer?.cancel();
      _timer = null;
    }
  }

  static void _report() {
    _timer = null;
    if (_open.isEmpty) return;
    final late = [
      for (final watch in _open)
        if (watch._age >= patience) watch,
    ]..sort((a, b) => b._age.compareTo(a._age));
    if (late.isNotEmpty) {
      final oldest = late.first;
      final byStep = <String, int>{};
      for (final watch in late) {
        byStep.update(watch.step, (count) => count + 1, ifAbsent: () => 1);
      }
      Logs().w(
        'Media loads: ${_open.length} waiting, ${late.length} for over '
        '${patience.inSeconds} s. Oldest ${oldest._age.inSeconds} s '
        'in "${oldest.step}" (${oldest.what}). By step: '
        '${byStep.entries.map((e) => '"${e.key}" ${e.value}').join(', ')}.',
      );
    }
    _timer = makeTimer(patience, _report);
  }
}

/// The app's HTTP client, which marks the request and the reading of its
/// body as steps of the media load it is made for (see [MediaLoadWatch]).
/// Other requests pass through untouched.
class MediaLoadHttpClient extends http.BaseClient {
  final http.Client _inner;

  MediaLoadHttpClient(this._inner);

  static const waiting = 'http request, waiting for the response';
  static const receiving = 'http response, receiving the body';

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    final watch = MediaLoadWatch.current;
    if (watch == null) return _inner.send(request);
    watch._enter(waiting);
    final http.StreamedResponse response;
    try {
      response = await _inner.send(request);
    } finally {
      watch._leave(waiting);
    }
    watch._enter(receiving);
    void done() => watch._leave(receiving);
    return http.StreamedResponse(
      response.stream.transform(
        StreamTransformer.fromHandlers(
          handleDone: (sink) {
            done();
            sink.close();
          },
          handleError: (error, stack, sink) {
            done();
            sink.addError(error, stack);
          },
        ),
      ),
      response.statusCode,
      contentLength: response.contentLength,
      request: response.request,
      headers: response.headers,
      isRedirect: response.isRedirect,
      persistentConnection: response.persistentConnection,
      reasonPhrase: response.reasonPhrase,
    );
  }

  @override
  void close() => _inner.close();
}
