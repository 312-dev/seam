// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:fluffychat/config/setting_keys.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:matrix/matrix.dart';

/// What an event that arrived in the open chat is felt as.
enum IncomingCue {
  /// A message or sticker from someone else.
  message,

  /// A reaction from someone else to a message of the user's own.
  reaction,
}

/// The feedback of the chat, modelled on what iMessage plays (see
/// `docs/haptics.md` for each event, its source and its Android
/// behaviour). It plays the stock [HapticFeedback] types, which Flutter turns
/// into UIKit feedback generators on iOS and `View.performHapticFeedback`
/// constants on Android, and so follows the phone's touch feedback setting
/// there. Desktop and web feel nothing. [AppSettings.hapticFeedback] turns
/// all of it off. Typing indicators and read receipts are never felt.
class Haptics {
  /// The service the chat plays through. Tests may put another here.
  static Haptics instance = Haptics();

  /// The shortest time between two feedbacks for incoming events, so a burst
  /// of messages, or a busy group, is felt once.
  static const incomingInterval = Duration(seconds: 1);

  /// How old an event may be, by its server timestamp, and still count as
  /// having just arrived. Anything older is history, or was caught up on
  /// after the app was away.
  static const freshness = Duration(seconds: 30);

  final DateTime Function() _now;
  final bool Function() _enabled;
  final bool Function() _supported;
  DateTime? _lastIncoming;

  Haptics({
    DateTime Function()? now,
    bool Function()? enabled,
    bool Function()? supported,
  }) : _now = now ?? DateTime.now,
       _enabled = enabled ?? (() => AppSettings.hapticFeedback.value),
       _supported = supported ?? _onPhone;

  static bool _onPhone() =>
      !kIsWeb &&
      (defaultTargetPlatform == TargetPlatform.android ||
          defaultTargetPlatform == TargetPlatform.iOS);

  bool get _active => _supported() && _enabled();

  /// The user's message was handed to the send queue. One light tap, as
  /// the message leaves.
  void messageSent() {
    if (_active) HapticFeedback.lightImpact();
  }

  /// A message from someone else arrived while its chat is open. A softer
  /// tick than a send, at most once per [incomingInterval].
  void messageReceivedInOpenChat() => _incoming();

  /// Someone reacted to a message of the user's while its chat is open.
  /// Shares the throttle of [messageReceivedInOpenChat].
  void reactionReceived() => _incoming();

  /// The user picked a reaction, by double tap, the reaction bar, the
  /// context menu or a tap on an existing reaction.
  void reactionChosen() {
    if (_active) HapticFeedback.mediumImpact();
  }

  /// A long press opened the message menu with its reaction bar, the
  /// moment iMessage opens its tapback menu.
  void messageMenuOpened() {
    if (_active) HapticFeedback.heavyImpact();
  }

  /// A swipe on a message or a chat crossed the point where letting go
  /// commits it, as iMessage's swipe to reply does.
  void thresholdCrossed() {
    if (_active) HapticFeedback.lightImpact();
  }

  void _incoming() {
    if (!_active) return;
    final now = _now();
    final last = _lastIncoming;
    if (last != null && now.difference(last) < incomingInterval) return;
    _lastIncoming = now;
    HapticFeedback.selectionClick();
  }

  /// Plays the feedback for [event], which just joined the open chat's
  /// timeline, when [incomingCue] says it earns one.
  void eventArrived(
    Event event, {
    required bool timelineLive,
    Event? Function(String eventId)? lookup,
  }) {
    final cue = incomingCue(
      event,
      timelineLive: timelineLive,
      now: _now(),
      lookup: lookup,
    );
    switch (cue) {
      case IncomingCue.message:
        messageReceivedInOpenChat();
      case IncomingCue.reaction:
        reactionReceived();
      case null:
        break;
    }
  }

  /// Whether [event], which just joined the timeline of an open chat,
  /// should be felt, and as what.
  ///
  /// Nothing is felt for: the user's own events (the echo of a send), edits,
  /// redacted events, anything but a message, sticker or reaction (typing
  /// and read receipts are not timeline events, and state events and
  /// redactions are not felt), events that are not yet synced, events older
  /// than [freshness] (backfill, or a catch-up after the app was away), and
  /// any event while the timeline is still opening ([timelineLive] false).
  /// A reaction is felt only when [lookup] finds the message it reacts to
  /// and that is the user's own.
  @visibleForTesting
  static IncomingCue? incomingCue(
    Event event, {
    required bool timelineLive,
    required DateTime now,
    Event? Function(String eventId)? lookup,
  }) {
    if (!timelineLive) return null;
    if (event.senderId == event.room.client.userID) return null;
    if (!event.status.isSynced || event.redacted) return null;
    if (now.difference(event.originServerTs) > freshness) return null;
    if (event.relationshipType == RelationshipTypes.edit) return null;
    switch (event.type) {
      case EventTypes.Message:
      case EventTypes.Sticker:
        return IncomingCue.message;
      case EventTypes.Reaction:
        final targetId = event.relationshipEventId;
        if (targetId == null || lookup == null) return null;
        final target = lookup(targetId);
        if (target == null || target.senderId != event.room.client.userID) {
          return null;
        }
        return IncomingCue.reaction;
      default:
        return null;
    }
  }
}
