// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/foundation.dart';
import 'package:matrix/matrix.dart';

/// The user's own messages that wait in their room's send queue behind an
/// earlier message the server has not accepted yet.
///
/// Prototype for the send-order mockup (test/mockups/send_order_test.dart):
/// it holds only what a test marks, so the chat can draw a queued message
/// and its menu can offer to cancel it. Nothing sends through it yet.
abstract final class SendQueue {
  static final _queued = <String>{};

  /// Whether [event] is still sending and waits behind an earlier message.
  static bool isQueued(Event event) =>
      event.status.isSending &&
      _queued.contains(event.transactionId ?? event.eventId);

  /// Whether [event] is the user's own message that the server has not
  /// accepted yet, which can still be called back.
  static bool canCancel(Event event) =>
      event.status.isSending && event.senderId == event.room.client.userID;

  /// Marks the messages sent as [txids] as queued, replacing any marked
  /// before.
  @visibleForTesting
  static void debugSetQueued(Iterable<String> txids) => _queued
    ..clear()
    ..addAll(txids);
}
