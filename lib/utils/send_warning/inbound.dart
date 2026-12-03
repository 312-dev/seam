// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:fluffychat/utils/room_kind.dart';
import 'package:matrix/matrix.dart';

/// The newest message the other person sent, which the send warnings
/// compare the network and address of a new message against.
class InboundMessage {
  final String roomId;
  final String eventId;
  final DateTime sentAt;

  const InboundMessage({
    required this.roomId,
    required this.eventId,
    required this.sentAt,
  });

  static InboundMessage of(Event event) => InboundMessage(
    roomId: event.roomId ?? event.room.id,
    eventId: event.eventId,
    sentAt: event.originServerTs,
  );

  @override
  String toString() => 'InboundMessage($roomId, $eventId, $sentAt)';
}

/// The event types that count as the other person writing: messages,
/// stickers, polls, and messages that could not be decrypted yet.
const _messageTypes = {
  EventTypes.Message,
  EventTypes.Sticker,
  EventTypes.Encrypted,
  PollEventContent.startType,
};

/// Whether [event], in [room], is a message from a person other than the
/// user: not the user's own (sent from any device, Seam or the network's own
/// app), and not from a service member such as the bridge bot
/// ([RoomKind.countsAsPerson]).
bool isInboundMessage(Room room, Event event) =>
    _messageTypes.contains(event.type) && room.countsAsPerson(event.senderId);

/// The newest message the other person sent in any of [rooms], from what is
/// in memory: each room's last event and the [loaded] timeline events (the
/// chat's timeline, which may hold several rooms' events). Null when none of
/// it is from them.
InboundMessage? lastInboundInMemory(
  Iterable<Room> rooms, {
  Iterable<Event> loaded = const [],
}) {
  Event? newest;
  for (final room in rooms) {
    final event = _newestInbound(room, loaded);
    if (event != null &&
        (newest == null ||
            event.originServerTs.isAfter(newest.originServerTs))) {
      newest = event;
    }
  }
  return newest == null ? null : InboundMessage.of(newest);
}

/// The newest message the other person sent in any of [rooms]. A room whose
/// last event is the user's, and whose [loaded] events hold nothing from
/// them, is looked up in the events stored on the device, so a reply the
/// user wrote last does not hide the message it answered.
Future<InboundMessage?> lastInboundMessage(
  Iterable<Room> rooms, {
  Iterable<Event> loaded = const [],
}) async {
  Event? newest;
  for (final room in rooms) {
    final event =
        _newestInbound(room, loaded) ?? await _newestStoredInbound(room);
    if (event != null &&
        (newest == null ||
            event.originServerTs.isAfter(newest.originServerTs))) {
      newest = event;
    }
  }
  return newest == null ? null : InboundMessage.of(newest);
}

/// The newest message from the other person in [room] among its last event
/// and the [loaded] events that are in it. The last event, when it is from
/// them, is the newest of the room's; otherwise the loaded events, which
/// run back from the newest without gaps, hold the newest of theirs if they
/// hold any.
Event? _newestInbound(Room room, Iterable<Event> loaded) {
  final last = room.lastEvent;
  if (last != null && isInboundMessage(room, last)) return last;
  Event? newest;
  for (final event in loaded) {
    if ((event.roomId ?? event.room.id) != room.id) continue;
    if (!isInboundMessage(room, event)) continue;
    if (newest == null || event.originServerTs.isAfter(newest.originServerTs)) {
      newest = event;
    }
  }
  return newest;
}

/// How many of a room's stored events are looked through for the other
/// person's newest message.
const _storedLookback = 50;

Future<Event?> _newestStoredInbound(Room room) async {
  final List<Event> events;
  try {
    events = await room.client.database.getEventList(
      room,
      limit: _storedLookback,
    );
  } catch (e, s) {
    Logs().w('Unable to read the stored events of ${room.id}', e, s);
    return null;
  }
  Event? newest;
  for (final event in events) {
    if (!isInboundMessage(room, event)) continue;
    if (newest == null || event.originServerTs.isAfter(newest.originServerTs)) {
      newest = event;
    }
  }
  return newest;
}
