// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';
import 'dart:io';

import 'package:fluffychat/utils/prepare_media.dart';
import 'package:fluffychat/utils/send_queue.dart';
import 'package:http/http.dart' as http;
import 'package:matrix/matrix.dart';

/// Whether [error], which ended a send, may pass when the send is tried
/// again: no connection or a timeout, or the server rate limiting or
/// failing on its side. Anything else (the server refusing the message, a
/// file too big or of a kind the chat does not take, a file that could not
/// be read) is for good.
bool isTemporarySendFailure(Object error) => switch (error) {
  MatrixException(:final error, :final response) =>
    error == MatrixError.M_LIMIT_EXCEEDED || (response?.statusCode ?? 0) >= 500,
  IOException() || TimeoutException() || http.ClientException() => true,
  _ => false,
};

/// Thrown where a send runs ahead of its turn ([runAheadOfTurn]) and the
/// turn says it must not go: it was cancelled, or an earlier message of its
/// cluster failed on the connection ([SendTurn.clusterFailed]). A
/// [MatrixException], so that `Room.sendFileEvent` gives up at once rather
/// than trying the upload again.
class SendHeldException extends MatrixException {
  SendHeldException(this.turn)
    : super.fromJson({
        'errcode': 'CHAT_SEAM_SEND_HELD',
        'error': 'Not sent: ${turn.name}',
      });

  /// [SendTurn.cancelled] or [SendTurn.clusterFailed].
  final SendTurn turn;
}

const _aheadOfTurnKey = #seamQueuedSend;

/// Runs [send], the send of [queued] that may start before its turn: its
/// file's upload runs at once, and [awaitSendTurn], which the app's client
/// calls once an upload ends, holds it there until the turn comes, so its
/// event goes to the server in queue order.
Future<T> runAheadOfTurn<T>(QueuedSend queued, Future<T> Function() send) =>
    runZoned(send, zoneValues: {_aheadOfTurnKey: queued});

/// Waits, within [runAheadOfTurn], for the turn of the send it runs, and
/// throws [SendHeldException] when it must not go: cancelled before or
/// during its upload, or failed with its cluster. Does nothing elsewhere.
Future<void> awaitSendTurn() async {
  final queued = Zone.current[_aheadOfTurnKey];
  if (queued is! QueuedSend) return;
  final turn = await queued.turn;
  if (turn != SendTurn.go) throw SendHeldException(turn);
  // Cancelled while it uploaded: it is not sent at all.
  if (queued.cancelRequested) throw SendHeldException(SendTurn.cancelled);
  queued.sendingSince ??= DateTime.now();
}

/// How a send that the SDK ended without an event ID, and without an
/// exception, failed. The SDK tries again on a connection error until
/// [Client.sendTimelineEventTimeout] has passed, and gives up at once when
/// the server refuses: a failure that took the whole timeout is taken to be
/// a connection one. [elapsed] counts from when the send passed its turn,
/// so a file's upload ahead of it does not count; the upload of a
/// thumbnail, which follows the turn, does.
SendOutcome outcomeOfUnsent(Client client, Duration elapsed) =>
    elapsed >= client.sendTimelineEventTimeout
    ? SendOutcome.failedTemporarily
    : SendOutcome.failed;

/// Sends the message [content] to [room] in its turn ([SendQueue]): at once
/// when nothing sent before it in its cluster is unfinished, else after
/// that, showing in the chat as queued meanwhile. Completes with the event
/// ID, or null when the message was not sent (failed, or cancelled).
///
/// [inReplyTo] and the thread go to [Room.sendEvent] as they would without
/// the queue.
Future<String?> sendMessageInOrder(
  Room room,
  Map<String, Object?> content, {
  String? txid,
  Event? inReplyTo,
  String? threadRootEventId,
  String? threadLastEventId,
}) {
  final queued = SendQueue.of(
    room,
  ).enqueue(txid ?? room.client.generateUniqueTransactionId());
  return sendQueuedMessage(
    room,
    queued,
    content,
    inReplyTo: inReplyTo,
    threadRootEventId: threadRootEventId,
    threadLastEventId: threadLastEventId,
  );
}

/// [sendMessageInOrder] for a message whose place in the queue was taken
/// before, as a caption that follows its files takes it when they are sent.
Future<String?> sendQueuedMessage(
  Room room,
  QueuedSend queued,
  Map<String, Object?> content, {
  Event? inReplyTo,
  String? threadRootEventId,
  String? threadLastEventId,
}) async {
  final queue = SendQueue.of(room);
  final txid = queued.txid;
  final shown = queued.waiting;
  if (shown) {
    await showQueuedMessage(
      room,
      txid,
      _withRelations(content, inReplyTo, threadRootEventId, threadLastEventId),
    );
  }
  switch (await queued.turn) {
    case SendTurn.cancelled:
      await removeSendingBubble(room, txid);
      return null;
    case SendTurn.clusterFailed:
      // Left failed, unsent, as it shows: the retry of its cluster sends it.
      if (!shown) {
        await showQueuedMessage(
          room,
          txid,
          _withRelations(
            content,
            inReplyTo,
            threadRootEventId,
            threadLastEventId,
          ),
        );
      }
      await setSendStatus(room, txid, EventStatus.error);
      queue.finish(queued, SendOutcome.failedTemporarily);
      return null;
    case SendTurn.go:
      break;
  }
  final started = DateTime.now();
  String? eventId;
  try {
    eventId = await room.sendEvent(
      Map<String, dynamic>.of(content),
      txid: txid,
      inReplyTo: inReplyTo,
      threadRootEventId: threadRootEventId,
      threadLastEventId: threadLastEventId,
    );
  } catch (e) {
    queue.finish(
      queued,
      isTemporarySendFailure(e)
          ? SendOutcome.failedTemporarily
          : SendOutcome.failed,
    );
    rethrow;
  } finally {
    if (shown) releaseSendingPlaceholder(room, txid);
  }
  queue.finish(
    queued,
    eventId != null
        ? SendOutcome.sent
        : outcomeOfUnsent(room.client, DateTime.now().difference(started)),
  );
  await settleCancelRequest(room, queued, eventId);
  return eventId;
}

/// What a message cancelled while it was on its way becomes once its send
/// has ended: taken back from the chat when it was sent (as Undo send does,
/// which bridges pass on), removed when it failed.
Future<void> settleCancelRequest(
  Room room,
  QueuedSend queued,
  String? eventId,
) async {
  if (!queued.cancelRequested) return;
  try {
    if (eventId != null) {
      await room.redactEvent(eventId);
    } else {
      final event = await room.getEventById(queued.txid);
      if (event != null && !event.status.isSent) await event.cancelSend();
    }
  } catch (e, s) {
    Logs().w('Unable to take back a cancelled message', e, s);
  }
}

/// Cancels the user's own message [event], which the server has not
/// accepted. One still queued is removed and never sent. One on its way is
/// taken back once its send ends ([settleCancelRequest]): an upload or a
/// request under way cannot be stopped. Does nothing for a message the
/// queue does not run ([canCancelSending]).
Future<void> cancelSending(Event event) async {
  final room = event.room;
  final txid = sendTxidOf(event);
  if (SendQueue.of(room).cancel(txid)) await removeSendingBubble(room, txid);
}

/// Whether [event] is the user's own message, not accepted by the server
/// yet, that its room's send queue runs and so can cancel.
bool canCancelSending(Event event) =>
    event.status.isSending &&
    event.senderId == event.room.client.userID &&
    SendQueue.of(event.room).canCancel(sendTxidOf(event));

/// Whether [event] waits behind an earlier message in its room's queue.
bool isQueuedToSend(Event event) =>
    event.status.isSending &&
    SendQueue.of(event.room).isQueued(sendTxidOf(event));

/// Sends the user's failed message [event] again, in a new place at the end
/// of its room's send queue (see [SendQueue]), taken now: messages tried
/// again go to the server in the order they were tried again, each once the
/// one before it in its cluster is accepted. From the tap it shows as
/// sending at the newest end of [roomTimeline], its room's open timeline,
/// and stays there if it fails again ([showRetriedAtNewestEnd]).
Future<void> retryInQueue(Event event, {Timeline? roomTimeline}) async {
  final room = event.room;
  final queue = SendQueue.of(room);
  final queued = queue.enqueue(sendTxidOf(event));
  await showRetriedAtNewestEnd(room, queued.txid, roomTimeline);
  switch (await queued.turn) {
    case SendTurn.cancelled:
      return;
    case SendTurn.clusterFailed:
      await setSendStatus(room, queued.txid, EventStatus.error);
      queue.finish(queued, SendOutcome.failedTemporarily);
      return;
    case SendTurn.go:
      break;
  }
  final started = DateTime.now();
  String? eventId;
  try {
    // The event as it failed: Event.sendAgain sends only a failed one.
    eventId = await event.sendAgain();
  } catch (e, s) {
    Logs().w('Unable to send a failed message again', e, s);
    queue.finish(
      queued,
      isTemporarySendFailure(e)
          ? SendOutcome.failedTemporarily
          : SendOutcome.failed,
    );
    await setSendStatus(room, queued.txid, EventStatus.error);
    return;
  } finally {
    releaseSendingPlaceholder(room, queued.txid);
  }
  queue.finish(
    queued,
    eventId != null
        ? SendOutcome.sent
        : outcomeOfUnsent(room.client, DateTime.now().difference(started)),
  );
  await settleCancelRequest(room, queued, eventId);
}

/// [content] as the queued message shows it: with the relation to
/// [inReplyTo] or the thread that [Room.sendEvent] adds when it is sent.
Map<String, Object?> _withRelations(
  Map<String, Object?> content,
  Event? inReplyTo,
  String? threadRootEventId,
  String? threadLastEventId,
) {
  if (inReplyTo == null && threadRootEventId == null) return content;
  final replyTo = inReplyTo?.eventId ?? threadLastEventId;
  return {
    ...content,
    'm.relates_to': {
      if (threadRootEventId != null) ...{
        'event_id': threadRootEventId,
        'rel_type': RelationshipTypes.thread,
        'is_falling_back': inReplyTo == null,
      },
      if (replyTo != null) 'm.in_reply_to': {'event_id': replyTo},
    },
  };
}
