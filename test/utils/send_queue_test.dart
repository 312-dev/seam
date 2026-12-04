// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:fluffychat/utils/send_queue.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:matrix/matrix.dart';

import 'message_search/search_test_client.dart';

/// The queue's rules alone: clusters, turns, failures, cancelling and what
/// failed together (see docs/send-order.md).
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Client client;
  var rooms = 0;
  var now = DateTime(2026, 12, 4, 12, 42);

  setUpAll(() async {
    client = await createSearchTestClient();
  });

  setUp(() {
    now = DateTime(2026, 12, 4, 12, 42);
    SendQueue.clock = () => now;
  });

  tearDown(() => SendQueue.clock = DateTime.now);

  SendQueue queue() =>
      SendQueue.of(Room(id: '!queue${rooms++}:example.com', client: client));

  /// What [send]'s turn is, or null while it has not come.
  Future<SendTurn?> turnOf(QueuedSend send) async {
    SendTurn? turn;
    send.turn.then((value) => turn = value).ignore();
    await Future<void>.delayed(Duration.zero);
    return turn;
  }

  test('the first message goes at once, the next once it is sent', () async {
    final q = queue();
    final photo = q.enqueue('photo');
    final text = q.enqueue('text');
    expect(await turnOf(photo), SendTurn.go);
    expect(await turnOf(text), isNull);
    expect(q.isQueued('text'), isTrue);
    q.finish(photo, SendOutcome.sent);
    expect(await turnOf(text), SendTurn.go);
    expect(q.isQueued('text'), isFalse);
  });

  test(
    'a message sent after the window is not held by a stuck cluster',
    () async {
      final q = queue();
      q.enqueue('stuck upload');
      now = now.add(SendQueue.clusterWindow);
      final inWindow = q.enqueue('joins');
      expect(await turnOf(inWindow), isNull);
      now = now.add(const Duration(seconds: 1));
      final late = q.enqueue('late');
      expect(await turnOf(late), SendTurn.go);
    },
  );

  test('a message sent once the cluster drained starts its own', () async {
    final q = queue();
    final first = q.enqueue('first');
    q.finish(first, SendOutcome.failed);
    final second = q.enqueue('second');
    expect(await turnOf(second), SendTurn.go);
    // In the window, but not held by the failed one: a new cluster.
    expect(q.failedTogether('first'), ['first']);
  });

  test('a failure for good leaves the rest of the cluster going', () async {
    final q = queue();
    final photo = q.enqueue('photo');
    final text = q.enqueue('text');
    q.finish(photo, SendOutcome.failed);
    expect(await turnOf(text), SendTurn.go);
  });

  test('a failure that may pass fails the rest of its cluster, in order, and '
      'not what is sent after it', () async {
    final q = queue();
    final photo = q.enqueue('photo');
    final first = q.enqueue('first text');
    final second = q.enqueue('second text');
    q.finish(photo, SendOutcome.failedTemporarily);
    expect(await turnOf(first), SendTurn.clusterFailed);
    expect(await turnOf(second), isNull);
    q.finish(first, SendOutcome.failedTemporarily);
    expect(await turnOf(second), SendTurn.clusterFailed);
    q.finish(second, SendOutcome.failedTemporarily);
    expect(q.failedTogether('second text'), [
      'photo',
      'first text',
      'second text',
    ]);
    final later = q.enqueue('later');
    expect(await turnOf(later), SendTurn.go);
  });

  test('a queued message cancelled is never sent and holds nothing', () async {
    final q = queue();
    final photo = q.enqueue('photo');
    final text = q.enqueue('text');
    final after = q.enqueue('after');
    expect(q.canCancel('text'), isTrue);
    expect(q.cancel('text'), isTrue);
    expect(await turnOf(text), SendTurn.cancelled);
    expect(text.outcome, SendOutcome.cancelled);
    q.finish(photo, SendOutcome.sent);
    expect(await turnOf(after), SendTurn.go);
  });

  test('a message on its way cannot be stopped, only marked', () async {
    final q = queue();
    final photo = q.enqueue('photo');
    expect(q.cancel('photo'), isFalse);
    expect(photo.cancelRequested, isTrue);
    expect(q.canCancel('photo'), isFalse);
    expect(photo.finished, isFalse);
  });

  test('a message sent again leaves the cluster it failed with', () async {
    final q = queue();
    final a = q.enqueue('a');
    final b = q.enqueue('b');
    q.finish(a, SendOutcome.failedTemporarily);
    q.finish(b, SendOutcome.failedTemporarily);
    expect(q.failedTogether('a'), ['a', 'b']);
    final again = q.enqueue('b');
    expect(q.failedTogether('a'), ['a']);
    q.finish(again, SendOutcome.sent);
    q.forget('a');
    expect(q.failedTogether('a'), isEmpty);
  });
}
