// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';

import 'package:collection/collection.dart';
import 'package:flutter/foundation.dart';
import 'package:matrix/matrix.dart';

/// How one message's send ended, as its [SendQueue] counts it.
enum SendOutcome {
  /// The server accepted it.
  sent,

  /// Refused for a reason that trying again would not change (the server
  /// said no, the file is too big or of a kind the chat does not take, it
  /// could not be read). It stays failed where it is and the rest of its
  /// cluster goes on.
  failed,

  /// Failed on something that may pass (no connection, a timeout, the
  /// server busy or rate limiting). The messages after it in its cluster
  /// fail with it, unsent, so that the cluster can be tried again in order.
  failedTemporarily,

  /// Called back before it was sent, or not needed after all (a caption
  /// that went on its file).
  cancelled,
}

/// What a queued message does when its turn comes.
enum SendTurn {
  /// Send it.
  go,

  /// It was cancelled: send nothing.
  cancelled,

  /// An earlier message of its cluster failed on something that may pass:
  /// leave it failed, unsent, for the cluster to be tried again.
  clusterFailed,
}

/// One message's place in its room's [SendQueue], under its transaction ID.
class QueuedSend {
  QueuedSend._(this.txid, this._cluster);

  /// The transaction ID the message is sent with and shown under.
  final String txid;

  final _Cluster _cluster;
  final _turn = Completer<SendTurn>();

  /// How the send ended, once it has.
  SendOutcome? outcome;

  /// Whether the user asked to cancel the message after its turn had come,
  /// while it was on its way: if it is then sent it is taken back (Undo
  /// send), and if it fails it is removed.
  bool cancelRequested = false;

  /// Completes when the message may be sent, or must not be.
  Future<SendTurn> get turn => _turn.future;

  /// Whether its turn has come (or it was cancelled before it).
  bool get started => _turn.isCompleted;

  /// Whether it still waits behind an earlier message of its cluster.
  bool get waiting => !_turn.isCompleted;

  bool get finished => outcome != null;
}

class _Cluster {
  _Cluster(this.startedAt);

  final DateTime startedAt;
  final sends = <QueuedSend>[];

  /// Whether any of its messages has not finished sending.
  bool get open => sends.any((send) => !send.finished);
}

/// The order the user's own messages go to the server in, per room.
///
/// Messages sent close together form a cluster, and a cluster goes out one
/// message at a time, in the order they were sent: each waits until the one
/// before it is accepted by the server, has failed, or was cancelled. So a
/// text typed while photos upload goes out after them, instead of reaching
/// the server, the bridge and the other person first.
///
/// A message joins the room's current cluster when that cluster still has a
/// message not finished and began no more than [clusterWindow] ago. Else it
/// starts a cluster of its own, which does not wait for any earlier one: a
/// message sent once a cluster has drained or failed, or long after it
/// began, is never held behind a stuck upload.
///
/// Within a cluster, a message refused for good ([SendOutcome.failed]) stays
/// failed in its place and the rest go on; one that failed on something
/// that may pass ([SendOutcome.failedTemporarily]) fails the rest with it,
/// unsent, and [failedTogether] gives them all, in order, for one retry.
///
/// See docs/send-order.md.
class SendQueue {
  SendQueue._();

  static final _queues = Expando<SendQueue>('SendQueue');

  /// The queue of [room].
  static SendQueue of(Room room) => _queues[room] ??= SendQueue._();

  /// How long after a cluster's first message a later one may still join
  /// it. The report this came from had four photos and their texts sent
  /// over 25 seconds, uploading for 35; two minutes covers a slow upload of
  /// a few photos while a cluster stuck on one upload holds nothing sent
  /// after it for longer than that.
  static const clusterWindow = Duration(minutes: 2);

  /// The time a message is queued at; tests replace it.
  @visibleForTesting
  static DateTime Function() clock = DateTime.now;

  _Cluster? _current;

  /// The messages known by transaction ID: those queued or under way, and
  /// those that failed, for [failedTogether].
  final _sends = <String, QueuedSend>{};

  /// Puts the message [txid] at the end of the room's queue. Its
  /// [QueuedSend.turn] completes at once when nothing earlier in its
  /// cluster is unfinished.
  QueuedSend enqueue(String txid) {
    final now = clock();
    var cluster = _current;
    if (cluster == null ||
        !cluster.open ||
        now.difference(cluster.startedAt) > clusterWindow) {
      cluster = _current = _Cluster(now);
    }
    final send = QueuedSend._(txid, cluster);
    cluster.sends.add(send);
    _sends[txid] = send;
    _advance(cluster);
    return send;
  }

  /// Records how [send] ended and lets the next message of its cluster go.
  /// Only the first outcome counts.
  void finish(QueuedSend send, SendOutcome outcome) {
    if (send.finished) return;
    send.outcome = outcome;
    // Ended before its turn came (refused while it was being prepared).
    if (!send._turn.isCompleted) send._turn.complete(SendTurn.cancelled);
    if (outcome == SendOutcome.sent || outcome == SendOutcome.cancelled) {
      if (identical(_sends[send.txid], send)) _sends.remove(send.txid);
    }
    _advance(send._cluster);
  }

  /// Cancels the message [txid]. True when it had not started and will not
  /// be sent. False when it is unknown, finished, or already on its way, in
  /// which case it is marked [QueuedSend.cancelRequested].
  bool cancel(String txid) {
    final send = _sends[txid];
    if (send == null || send.finished) return false;
    send.cancelRequested = true;
    if (send.started) return false;
    send._turn.complete(SendTurn.cancelled);
    finish(send, SendOutcome.cancelled);
    return true;
  }

  /// Whether the message [txid] waits behind an earlier one.
  bool isQueued(String txid) => _sends[txid]?.waiting ?? false;

  /// Whether the message [txid] is queued or under way here and can still
  /// be cancelled.
  bool canCancel(String txid) {
    final send = _sends[txid];
    return send != null && !send.finished && !send.cancelRequested;
  }

  /// The transaction IDs of the messages of [txid]'s cluster that failed,
  /// [txid]'s among them, in the order they were sent; empty when [txid]
  /// is not a failed message this queue knows. A message tried again since,
  /// or cancelled, is left out.
  List<String> failedTogether(String txid) {
    final send = _sends[txid];
    if (send == null || !_isFailed(send)) return const [];
    return [
      for (final other in send._cluster.sends)
        if (_isFailed(other) && identical(_sends[other.txid], other))
          other.txid,
    ];
  }

  /// Forgets the failed message [txid], once it is removed.
  void forget(String txid) {
    final send = _sends[txid];
    if (send != null && send.finished) _sends.remove(txid);
  }

  static bool _isFailed(QueuedSend send) =>
      send.outcome == SendOutcome.failed ||
      send.outcome == SendOutcome.failedTemporarily;

  /// Gives the turn to the first unfinished message of [cluster] when it
  /// has not had it, and to nothing while one is under way.
  void _advance(_Cluster cluster) {
    for (final (index, send) in cluster.sends.indexed) {
      if (send.finished) continue;
      if (send.started) return;
      final previous = cluster.sends
          .take(index)
          .lastWhereOrNull((other) => other.outcome != SendOutcome.cancelled);
      send._turn.complete(
        previous?.outcome == SendOutcome.failedTemporarily
            ? SendTurn.clusterFailed
            : SendTurn.go,
      );
      return;
    }
  }
}

/// The transaction ID [event] was sent with, or its ID while it is a local
/// echo.
String sendTxidOf(Event event) => event.transactionId ?? event.eventId;
