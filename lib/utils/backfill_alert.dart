// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:fluffychat/utils/matrix_features.dart';
import 'package:matrix/matrix.dart';

/// An event older than this when it arrives is history, not news.
const backfillMaxAge = Duration(minutes: 5);

/// How far behind the newest event already notified for a room an event may
/// be and still count as late news rather than history.
const backfillOrderTolerance = Duration(seconds: 2);

/// Notifications for one room that make a burst, within [backfillBurstWindow].
const backfillBurstSize = 5;
const backfillBurstWindow = Duration(seconds: 10);

/// Within a burst, an event this old is history.
const backfillBurstMinAge = Duration(seconds: 30);

/// Why an incoming event is taken as bridge backfill.
///
/// A bridge that backfills sends past messages as ordinary events, with
/// their original timestamps and no marker in the content. Two signals tell
/// them from news:
///
/// - [beforeRoomCreated]: the event predates the room's `m.room.create`.
///   Nothing live can, so this is exact, and it holds for anyone's events.
/// - [old]: a bridge's ghost sent an event much older than now, as after a
///   bridge restart catches up on a room that exists. Only for ghosts, so a
///   person's late message from a flaky connection still alerts.
///
/// [outOfOrder] and [burst] add coverage for ghosts: an event behind the
/// newest one already notified, and a rush of events that are not fresh.
enum BackfillReason { beforeRoomCreated, old, outOfOrder, burst }

/// Keeps what is needed to tell backfill from news, per room: the newest
/// event time already notified and when notifications arrived. The state is
/// kept in memory, so it starts empty with the process.
class BackfillDetector {
  final Map<String, DateTime> _newestNotified = {};
  final Map<String, List<DateTime>> _arrivals = {};

  /// Decides whether an event of [roomId] sent at [eventTime] is backfill,
  /// at [now]. [roomCreated] is the room's creation time when known and
  /// [fromBridge] whether a bridge ghost sent the event. Counts the event as
  /// an arrival, and when it is news also as the newest notified.
  BackfillReason? classify({
    required String roomId,
    required DateTime eventTime,
    DateTime? roomCreated,
    bool fromBridge = false,
    DateTime? now,
  }) {
    now ??= DateTime.now();
    final arrivals = (_arrivals[roomId] ??= [])
      ..removeWhere((t) => now!.difference(t) > backfillBurstWindow)
      ..add(now);
    final age = now.difference(eventTime);
    final newest = _newestNotified[roomId];

    BackfillReason? reason;
    if (roomCreated != null && eventTime.isBefore(roomCreated)) {
      reason = BackfillReason.beforeRoomCreated;
    } else if (fromBridge) {
      if (age > backfillMaxAge) {
        reason = BackfillReason.old;
      } else if (newest != null &&
          eventTime.isBefore(newest.subtract(backfillOrderTolerance))) {
        reason = BackfillReason.outOfOrder;
      } else if (arrivals.length >= backfillBurstSize &&
          age > backfillBurstMinAge) {
        reason = BackfillReason.burst;
      }
    }
    if (reason == null && (newest == null || eventTime.isAfter(newest))) {
      _newestNotified[roomId] = eventTime;
    }
    return reason;
  }

  /// Whether a notification was already posted for backfill in a room
  /// since the last news, so the rest of a burst can be dropped.
  final Set<String> _summarized = {};

  /// True once per room until [noteNews] is called: the first backfill event
  /// gets one silent notification, the others none.
  bool firstBackfill(String roomId) => _summarized.add(roomId);

  /// Marks that news arrived in [roomId], so a later backfill burst gets its
  /// own silent notification.
  void noteNews(String roomId) => _summarized.remove(roomId);
}

/// Whether [event] was sent by a bridge's ghost: someone else in a bridged
/// room, not the bridge's own bot.
bool isBridgeGhostEvent(Event event, RoomBridge? bridge) =>
    bridge != null &&
    event.senderId != event.room.client.userID &&
    event.senderId != bridge.bot;

/// When [room] was created, or null when its create event is
/// not loaded.
DateTime? roomCreationTime(Room room) {
  final create = room.getState(EventTypes.RoomCreate);
  return create is MatrixEvent ? create.originServerTs : null;
}

/// The detector the notification paths share.
final BackfillDetector backfillDetector = BackfillDetector();
