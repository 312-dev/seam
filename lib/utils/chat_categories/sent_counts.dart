// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';
import 'dart:math';

import 'package:fluffychat/utils/chat_categories/category_rules.dart';
import 'package:flutter/foundation.dart';
import 'package:matrix/matrix.dart';

/// How many messages the user has sent in each chat, for the rule that a
/// chat the user has sent [sentForPersonal] messages to is Personal.
///
/// A chat's count is read once from the history stored on the device, then
/// kept up to date from syncs; listeners hear when a count changes. Counts
/// stop at [sentForPersonal], all the rule needs, and live only in memory.
class SentCounts extends ChangeNotifier {
  SentCounts(this.client, {Future<List<Event>> Function(Room room)? history})
    : _history = history ?? _storedHistory {
    _subscription = client.onSync.stream.listen(observe);
  }

  final Client client;
  final Future<List<Event>> Function(Room room) _history;
  StreamSubscription<SyncUpdate>? _subscription;

  final _counts = <String, int>{};
  final _reads = <String, Future<void>>{};

  /// The newest stored events a count is read from. A chat the user has
  /// written to three times in its last 500 events counts; one written to
  /// before that has its history paged in by any later message.
  static const int _scanned = 500;

  static Future<List<Event>> _storedHistory(Room room) =>
      room.client.database.getEventList(room, limit: _scanned);

  static const _sentTypes = {
    EventTypes.Message,
    EventTypes.Encrypted,
    EventTypes.Sticker,
  };

  bool _isSent(String type, String senderId) =>
      senderId == client.userID && _sentTypes.contains(type);

  /// The messages the user has sent in [room], at most [sentForPersonal],
  /// or null until its history is read. Starts that read.
  int? of(Room room) {
    final count = _counts[room.id];
    if (count == null) unawaited(ready(room));
    return count;
  }

  /// Completes once [room]'s count is known.
  Future<void> ready(Room room) => _reads[room.id] ??= _read(room);

  Future<void> _read(Room room) async {
    var count = 0;
    try {
      for (final event in await _history(room)) {
        if (_isSent(event.type, event.senderId)) count++;
        if (count >= sentForPersonal) break;
      }
    } catch (e, s) {
      Logs().w('Could not count the messages sent in ${room.id}', e, s);
    }
    _counts[room.id] = count;
    notifyListeners();
  }

  /// Adds the user's messages in [update] to the counts already read. A
  /// chat not read yet is left to its read, which finds them stored.
  @visibleForTesting
  void observe(SyncUpdate update) {
    var changed = false;
    for (final MapEntry(key: roomId, value: room)
        in update.rooms?.join?.entries ??
            <MapEntry<String, JoinedRoomUpdate>>[]) {
      final count = _counts[roomId];
      if (count == null || count >= sentForPersonal) continue;
      final sent =
          room.timeline?.events
              ?.where((event) => _isSent(event.type, event.senderId))
              .length ??
          0;
      if (sent == 0) continue;
      _counts[roomId] = min(count + sent, sentForPersonal);
      changed = true;
    }
    if (changed) notifyListeners();
  }

  @override
  void dispose() {
    _subscription?.cancel();
    super.dispose();
  }
}
