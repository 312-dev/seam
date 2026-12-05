// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:fluffychat/utils/room_kind.dart';
import 'package:flutter/foundation.dart';
import 'package:matrix/matrix.dart';

/// An own message that reached the server but that the room's bridge could
/// not deliver to the other network.
@immutable
class BridgeSendFailure {
  /// What the bridge says went wrong, written for people, or null when it
  /// says nothing.
  final String? reason;

  const BridgeSendFailure({this.reason});
}

/// The own messages of a list of timeline events that the room's bridge
/// reported as not delivered, and the bridge's notices about them that the
/// timeline hides, since the failed message says the same.
///
/// mautrix bridgev2 bridges report on the messages they handle in two ways,
/// each switched on in the bridge's config (`internalSendMessageStatus` in
/// mautrix-go's `bridgev2/matrix/connector.go`):
///
/// - `message_status_events`: a [statusEventType] event from the bridge bot
///   that references the message (`rel_type` `m.reference`), with a
///   `status` of `SUCCESS`, `PENDING`, `FAIL_RETRIABLE` or `FAIL_PERMANENT`
///   and, on a failure, a `message` written for people
///   (`BeeperMessageStatusEventContent` in `event/beeper.go`). Its
///   `internal_error` is for bug reports and is never shown.
/// - `message_error_notices`: on a failure, an `m.notice` from the bridge
///   bot that replies to the message: "⚠️ Your message was not bridged: "
///   and the `message`, or "may not have been bridged" when the bridge is unsure
///   (`ToNoticeEvent` in `bridgev2/messagestatus.go`).
///
/// The newest status event about a message decides. Only without one does
/// a notice mark it failed, so a bridge with status events off is still
/// understood. Both must come from a service member of the room, the bridge
/// bot among them ([RoomKind.serviceMembers]), and a notice must also reply
/// to the user's own message and start with the bridge's own words, so no
/// ordinary message can mark anything failed.
class BridgeSendFailures {
  final Map<String, BridgeSendFailure> _failures;
  final Set<String> _hiddenNotices;

  const BridgeSendFailures._(this._failures, this._hiddenNotices);

  static const none = BridgeSendFailures._({}, {});

  /// The type of the event a bridge sends about each message it handles.
  static const statusEventType = 'com.beeper.message_send_status';

  static const _failedStatuses = {'FAIL_RETRIABLE', 'FAIL_PERMANENT'};

  /// The start of a bridge's error notice, up to the reason.
  static final _noticeStart = RegExp(
    '^⚠️? Your message (?:was not|may not have been) bridged: ',
  );

  /// The failures among [events], newest first as a timeline holds them.
  factory BridgeSendFailures.of(List<Event> events) {
    final own = <String>{};
    final statuses = <String, Event>{};
    final notices = <String, List<(Event, String)>>{};
    final service = <String, Set<String>>{};
    bool fromService(Event event) =>
        (service[event.room.id] ??= event.room.serviceMembers).contains(
          event.senderId,
        );

    for (final event in events) {
      if (event.senderId == event.room.client.userID) {
        if (event.status.isSent &&
            (event.type == EventTypes.Message ||
                event.type == EventTypes.Sticker)) {
          own.add(event.eventId);
        }
        continue;
      }
      if (event.type == statusEventType) {
        final target = event.relationshipEventId;
        if (target == null ||
            event.relationshipType != RelationshipTypes.reference ||
            !fromService(event)) {
          continue;
        }
        final known = statuses[target];
        if (known == null ||
            event.originServerTs.isAfter(known.originServerTs)) {
          statuses[target] = event;
        }
        continue;
      }
      if (event.type != EventTypes.Message ||
          event.messageType != MessageTypes.Notice) {
        continue;
      }
      final target = event.inReplyToEventId();
      if (target == null) continue;
      final reason = _noticeReason(event.body);
      if (reason == null || !fromService(event)) continue;
      (notices[target] ??= []).add((event, reason));
    }

    final failures = <String, BridgeSendFailure>{};
    final hidden = <String>{};
    for (final id in own) {
      final status = statuses[id];
      final targetNotices = notices[id] ?? const [];
      if (status != null) {
        if (!_failedStatuses.contains(status.content['status'])) continue;
        final message = status.content.tryGet<String>('message')?.trim();
        failures[id] = BridgeSendFailure(
          reason: message == null || message.isEmpty ? null : message,
        );
      } else if (targetNotices.isNotEmpty) {
        // The newest notice, as the timeline lists it first.
        final reason = targetNotices.first.$2;
        failures[id] = BridgeSendFailure(
          reason: reason.isEmpty ? null : reason,
        );
      } else {
        continue;
      }
      hidden.addAll(targetNotices.map((notice) => notice.$1.eventId));
    }
    return BridgeSendFailures._(failures, hidden);
  }

  /// The text after the start of a bridge's error notice in [body], or null
  /// when [body] is not one. A quote of the message it answers, which older
  /// clients put first as a reply fallback, is skipped.
  static String? _noticeReason(String body) {
    final lines = body.split('\n');
    var start = 0;
    while (start < lines.length && lines[start].startsWith('>')) {
      start++;
    }
    if (start > 0 && start < lines.length && lines[start].isEmpty) start++;
    final text = lines.skip(start).join('\n');
    final match = _noticeStart.matchAsPrefix(text);
    if (match == null) return null;
    return text.substring(match.end).trim();
  }

  /// The failure of [event], or null when its bridge reported none.
  BridgeSendFailure? of(Event event) => _failures[event.eventId];

  /// Whether [event] is a bridge's notice about a message shown as failed.
  bool hides(Event event) => _hiddenNotices.contains(event.eventId);
}
