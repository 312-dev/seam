// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';

import 'package:matrix/matrix.dart';

/// Logs the steps of one flow at info level, each with how long it took,
/// and warns while a step is still running after [slow].
///
/// Release builds write info and above to logcat (`LogcatMirror`) but not
/// debug or verbose lines, so this is what names the step a flow stopped at
/// when an await never completes.
class StepTrace {
  /// Prefixes every line, such as `Notification tap`.
  final String name;

  /// How long a step may run before a warning says it is still running.
  final Duration slow;

  final Stopwatch _sinceStart = Stopwatch()..start();

  StepTrace(this.name, {this.slow = const Duration(seconds: 5)});

  /// Logs [message] at info level, with the time since the flow started.
  void note(String message) =>
      Logs().i('$name: $message (at ${_sinceStart.elapsedMilliseconds} ms)');

  /// Runs [body] as the step [step]: logs when it ends and how long it took,
  /// or that it failed, and warns once if it is still running after [slow].
  Future<T> step<T>(String step, Future<T> Function() body) async {
    final watch = Stopwatch()..start();
    final warning = Timer(
      slow,
      () => Logs().w('$name: $step still running after ${slow.inSeconds} s'),
    );
    try {
      final result = await body();
      Logs().i('$name: $step done in ${watch.elapsedMilliseconds} ms');
      return result;
    } catch (e) {
      // The caller sees the error, with its stack, as it did before.
      Logs().w('$name: $step failed after ${watch.elapsedMilliseconds} ms: $e');
      rethrow;
    } finally {
      warning.cancel();
    }
  }
}
