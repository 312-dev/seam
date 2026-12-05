// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';

import 'package:fluffychat/config/setting_keys.dart';
import 'package:fluffychat/pages/chat_list/push_rule_state_cache.dart';
import 'package:fluffychat/utils/chat_visibility.dart';
import 'package:fluffychat/utils/optimistic.dart';
import 'package:material_ui/material_ui.dart';
import 'package:matrix/matrix.dart';

/// The room account data that marks a chat unread by hand (MSC2867), which
/// [Room.markedUnread] reads.
const markedUnreadType = 'm.marked_unread';

/// What the unread state of a room is made of, as the chat list reads it.
typedef _Unread = ({
  int notifications,
  int highlights,
  bool marked,
  LatestReceiptStateData? receipt,
});

/// The chat list's quick actions on a room, made at once and sent behind
/// (see [Optimistic]). The SDK's own setters are not used: they skip the
/// request when the room already shows the value asked for, which it does
/// here by the time the request goes out.
extension QuickActions on Room {
  /// Names a change to [what] in this room of this account's client.
  String _key(String what) => '${identityHashCode(client)}|$id|$what';

  /// Adds the tag [tag] when [on], else removes it.
  Future<OptimisticResult> setTagQuickly(String tag, bool on) =>
      Optimistic.apply<bool>(
        key: _key('tag:$tag'),
        read: () => tags.containsKey(tag),
        write: (on) {
          final content = roomAccountData['m.tag']?.content;
          final tags = {
            ...?(content?['tags'] as Map?)?.cast<String, Object?>(),
          };
          if (on) {
            tags[tag] = tags[tag] ?? <String, Object?>{};
          } else {
            tags.remove(tag);
          }
          roomAccountData['m.tag'] = BasicEvent(
            type: 'm.tag',
            content: {...?content, 'tags': tags},
          );
        },
        value: on,
        send: (before) async {
          if (before == on) return;
          await (on ? addTag(tag) : removeTag(tag));
        },
      );

  /// Pins the chat when [pin], else unpins it.
  Future<OptimisticResult> setFavouriteQuickly(bool pin) =>
      setTagQuickly(TagType.favourite, pin);

  Future<OptimisticResult> setLowPriorityQuickly(bool lowPriority) =>
      setTagQuickly(TagType.lowPriority, lowPriority);

  _Unread get _unread => (
    notifications: notificationCount,
    highlights: highlightCount,
    marked: markedUnread,
    receipt: receiptState.global.latestOwnReceipt,
  );

  set _unread(_Unread value) {
    notificationCount = value.notifications;
    highlightCount = value.highlights;
    roomAccountData[markedUnreadType] = BasicEvent(
      type: markedUnreadType,
      content: {'unread': value.marked},
    );
    receiptState.global.latestOwnReceipt = value.receipt;
  }

  Future<void> _sendMarkedUnread(bool unread) => client.setAccountDataPerRoom(
    client.userID!,
    id,
    markedUnreadType,
    {'unread': unread},
  );

  /// Marks the chat unread by hand, as the chat list's dot shows it.
  Future<OptimisticResult> markUnreadQuickly() {
    final now = _unread;
    return Optimistic.apply<_Unread>(
      key: _key('unread'),
      read: () => _unread,
      write: (value) => _unread = value,
      value: (
        notifications: now.notifications,
        highlights: now.highlights,
        marked: true,
        receipt: now.receipt,
      ),
      send: (before) async {
        if (!before.marked) await _sendMarkedUnread(true);
      },
    );
  }

  /// Clears a manual unread mark and, when there are unread messages, moves
  /// the read marker to the newest event.
  Future<OptimisticResult> markReadQuickly() {
    final now = _unread;
    final last = lastEvent;
    final moveMarker = last != null && now.notifications > 0;
    return Optimistic.apply<_Unread>(
      key: _key('unread'),
      read: () => _unread,
      write: (value) => _unread = value,
      value: (
        notifications: 0,
        highlights: 0,
        marked: false,
        receipt: moveMarker
            ? LatestReceiptStateData(
                last.eventId,
                last.originServerTs.millisecondsSinceEpoch,
              )
            : now.receipt,
      ),
      send: (before) async {
        if (before.marked) await _sendMarkedUnread(false);
        if (moveMarker && before.notifications > 0) {
          await _readMarkers.run(
            () => setReadMarker(
              last.eventId,
              mRead: last.eventId,
              public: AppSettings.sendPublicReadReceipts.value,
            ),
          );
        }
      },
    );
  }

  /// Sets the chat's notifications to [state]; the chat list shows it at
  /// once through [CachedPushRuleState.cachedPushRuleState].
  Future<OptimisticResult> setPushRuleStateQuickly(PushRuleState state) {
    final key = _key('push');
    return Optimistic.apply<PushRuleState>(
      key: key,
      read: () => cachedPushRuleState,
      write: (value) => CachedPushRuleState.showPending(this, key, value),
      value: state,
      send: (before) => _sendPushRuleState(before, state),
    );
  }

  /// The requests that take the push rules from [from] to [to], as
  /// [Room.setPushRuleState] makes them.
  Future<void> _sendPushRuleState(PushRuleState from, PushRuleState to) async {
    if (from == to) return;
    switch (to) {
      case PushRuleState.notify:
        await client.deletePushRule(
          from == PushRuleState.dontNotify
              ? PushRuleKind.override
              : PushRuleKind.room,
          id,
        );
      case PushRuleState.mentionsOnly:
        if (from == PushRuleState.dontNotify) {
          await client.deletePushRule(PushRuleKind.override, id);
        }
        await client.setPushRule(PushRuleKind.room, id, []);
      case PushRuleState.dontNotify:
        if (from == PushRuleState.mentionsOnly) {
          await client.deletePushRule(PushRuleKind.room, id);
        }
        await client.setPushRule(
          PushRuleKind.override,
          id,
          [],
          conditions: [
            PushCondition(
              kind: PushRuleConditions.eventMatch.name,
              key: 'room_id',
              pattern: id,
            ),
          ],
        );
    }
  }

  /// Pins the messages [eventIds] in the room, in place of those pinned.
  Future<OptimisticResult> setPinnedEventsQuickly(List<String> eventIds) =>
      Optimistic.apply<List<String>>(
        key: _key('pinned'),
        read: () => pinnedEventIds,
        write: (ids) => setState(
          StrippedStateEvent(
            type: EventTypes.RoomPinnedEvents,
            content: {'pinned': ids},
            senderId: client.userID!,
            stateKey: '',
          ),
        ),
        value: eventIds,
        send: (_) => setPinnedEvents(eventIds),
      );

  /// Archives the chat when [archived] (see [ChatVisibility.archive]), else
  /// puts it back in the chat list.
  Future<OptimisticResult> setArchivedQuickly(bool archived) {
    final marker = <String, Object?>{
      if (archived) 'event_id': lastEvent?.eventId,
    };
    return Optimistic.apply<Map<String, Object?>?>(
      key: _key('archived'),
      read: () => roomAccountData[ChatVisibility.archivedType]?.content,
      write: (content) {
        if (content == null) {
          roomAccountData.remove(ChatVisibility.archivedType);
        } else {
          roomAccountData[ChatVisibility.archivedType] = BasicEvent(
            type: ChatVisibility.archivedType,
            content: content,
          );
        }
      },
      value: marker,
      send: (_) => client.setAccountDataPerRoom(
        client.userID!,
        id,
        ChatVisibility.archivedType,
        marker,
      ),
    );
  }
}

/// Read markers on their way, ten at a time, so marking every chat read on
/// a large account is not rate limited.
final _readMarkers = _Pool(10);

class _Pool {
  final int size;
  int _running = 0;
  final _waiting = <Completer<void>>[];

  _Pool(this.size);

  Future<T> run<T>(Future<T> Function() request) async {
    if (_running >= size) {
      final turn = Completer<void>();
      _waiting.add(turn);
      await turn.future;
    }
    _running++;
    try {
      return await request();
    } finally {
      _running--;
      if (_waiting.isNotEmpty) _waiting.removeAt(0).complete();
    }
  }
}

/// Waits for [changes] and, when any was refused and put back, says so
/// with [failure] in a snack bar on [messenger]. Returns whether all went
/// through.
Future<bool> reportQuickActions(
  ScaffoldMessengerState messenger,
  String failure,
  Iterable<Future<OptimisticResult>> changes,
) async {
  final results = await Future.wait(changes);
  if (!results.contains(OptimisticResult.failed)) return true;
  // Over whatever the action showed, such as its Undo, which no longer
  // applies.
  messenger
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(failure)));
  return false;
}
