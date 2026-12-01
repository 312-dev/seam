// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

// ignore_for_file: depend_on_referenced_packages

import 'dart:async';

import 'package:fake_async/fake_async.dart';
import 'package:fluffychat/utils/step_trace.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:matrix/matrix.dart';

void main() {
  final logged = <LogEvent>[];
  LogCallback? previous;

  setUp(() {
    logged.clear();
    previous = Logs().onLog;
    Logs().onLog = logged.add;
  });

  tearDown(() => Logs().onLog = previous);

  List<String> lines(Level level) =>
      logged.where((e) => e.level == level).map((e) => e.title).toList();

  test('each step is logged at info level when it ends', () async {
    final trace = StepTrace('Flow')..note('started');
    expect(await trace.step('first', () async => 1), 1);
    await trace.step('second', () async {});
    expect(lines(Level.info), [
      startsWith('Flow: started'),
      startsWith('Flow: first done in'),
      startsWith('Flow: second done in'),
    ]);
    expect(lines(Level.warning), isEmpty);
  });

  test('a step still running after five seconds is named in a warning', () {
    fakeAsync((async) {
      final never = Completer<void>();
      final trace = StepTrace('Flow');
      unawaited(trace.step('stuck', () => never.future));
      async.elapse(const Duration(seconds: 4));
      expect(lines(Level.warning), isEmpty);
      async.elapse(const Duration(seconds: 2));
      expect(lines(Level.warning), ['Flow: stuck still running after 5 s']);
      // Once only, however long it stays stuck.
      async.elapse(const Duration(minutes: 1));
      expect(lines(Level.warning), hasLength(1));
    });
  });

  test('a failing step is logged and its error reaches the caller', () async {
    final trace = StepTrace('Flow');
    await expectLater(
      trace.step<void>('broken', () async => throw StateError('no')),
      throwsStateError,
    );
    expect(lines(Level.warning), [
      allOf(startsWith('Flow: broken failed after'), endsWith('Bad state: no')),
    ]);
  });
}
