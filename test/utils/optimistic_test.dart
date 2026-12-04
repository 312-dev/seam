// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';

import 'package:fluffychat/utils/optimistic.dart';
import 'package:flutter_test/flutter_test.dart';

/// A toggle shown on screen ([shown]) and held by a fake server, which
/// answers each request when the test completes its completer.
class _Toggle {
  final String key;
  bool shown = false;
  bool held = false;
  final sent = <bool>[];
  final answers = <Completer<void>>[];

  _Toggle(this.key);

  Future<OptimisticResult> set(bool value) => Optimistic.apply<bool>(
    key: key,
    read: () => shown,
    write: (value) => shown = value,
    value: value,
    send: (before) async {
      if (before == value) return;
      sent.add(value);
      final answer = Completer<void>();
      answers.add(answer);
      await answer.future;
      held = value;
    },
  );
}

void main() {
  var keys = 0;
  late _Toggle toggle;

  setUp(() => toggle = _Toggle('toggle ${keys++}'));

  test('the change shows at once and is sent behind', () async {
    final result = toggle.set(true);
    expect(toggle.shown, isTrue);
    expect(Optimistic.isPending(toggle.key), isTrue);
    await pumpEventQueue();
    expect(toggle.sent, [true]);
    toggle.answers.single.complete();
    expect(await result, OptimisticResult.sent);
    expect(toggle.shown, isTrue);
    expect(toggle.held, isTrue);
    expect(Optimistic.isPending(toggle.key), isFalse);
  });

  test('a refused change goes back to what the server holds', () async {
    final result = toggle.set(true);
    await pumpEventQueue();
    toggle.answers.single.completeError(Exception('refused'));
    expect(await result, OptimisticResult.failed);
    expect(toggle.shown, isFalse);
    expect(Optimistic.isPending(toggle.key), isFalse);
  });

  test(
    'changes are sent one at a time, in order, ending on the last',
    () async {
      final results = [toggle.set(true), toggle.set(false), toggle.set(true)];
      expect(toggle.shown, isTrue);
      await pumpEventQueue();
      // The second waits for the first answer.
      expect(toggle.sent, [true]);
      toggle.answers[0].complete();
      await pumpEventQueue();
      expect(toggle.sent, [true, false]);
      toggle.answers[1].complete();
      await pumpEventQueue();
      toggle.answers[2].complete();
      expect(await Future.wait(results), [
        OptimisticResult.sent,
        OptimisticResult.sent,
        OptimisticResult.sent,
      ]);
      expect(toggle.sent, [true, false, true]);
      expect(toggle.shown, isTrue);
      expect(toggle.held, isTrue);
    },
  );

  test(
    'an older change refused after a newer one leaves the newer one',
    () async {
      final first = toggle.set(true);
      final second = toggle.set(false);
      await pumpEventQueue();
      toggle.answers[0].completeError(Exception('refused'));
      expect(await first, OptimisticResult.superseded);
      // Still showing the newer change, which the server already holds, so
      // nothing more is sent.
      expect(toggle.shown, isFalse);
      expect(await second, OptimisticResult.sent);
      expect(toggle.sent, [true]);
      expect(toggle.shown, isFalse);
    },
  );

  test('the newest change refused goes back to the last one taken', () async {
    final first = toggle.set(true);
    final second = toggle.set(false);
    await pumpEventQueue();
    toggle.answers[0].complete();
    await pumpEventQueue();
    toggle.answers[1].completeError(Exception('refused'));
    expect(await first, OptimisticResult.sent);
    expect(await second, OptimisticResult.failed);
    expect(toggle.shown, isTrue);
    expect(toggle.held, isTrue);
  });

  test('every change and every rollback fires changes', () async {
    var fired = 0;
    final subscription = Optimistic.changes.listen((_) => fired++);
    addTearDown(subscription.cancel);
    final result = toggle.set(true);
    expect(fired, 1);
    await pumpEventQueue();
    toggle.answers.single.completeError(Exception('refused'));
    await result;
    expect(fired, 2);
  });
}
