// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';

import 'package:fluffychat/utils/merged_contacts/merged_contact.dart';
import 'package:flutter/foundation.dart';
import 'package:matrix/matrix.dart' hide MediaKind;

import 'media_browser_source.dart';
import 'media_index_cache.dart';
import 'media_merge.dart';
import 'room_media_index.dart';

/// How many reads in a row one [MediaBrowserSource.loadMore] makes to fill
/// its page. Past that it returns as soon as the list has grown at all, so
/// a kind that is rare in a long history (a link every few hundred
/// messages) shows what it has instead of holding the page back.
const _readsPerPage = 4;

/// The media of the rooms behind [indexes] as one list per kind.
///
/// With one room the lists are the index's own. With several they are
/// merged by time and cut at the horizon: the newest point down to which
/// some room has not been read yet. An item older than that waits, because
/// an unread room could still bring items that belong above it, and a list
/// that grows in its middle makes a grid jump. As rooms are read the
/// horizon moves back and the list grows at its end.
class IndexedMediaBrowserSource implements MediaBrowserSource {
  /// [release] is called with each index when the source is disposed, and
  /// [eventOf] builds the event of an item from its room and what the
  /// index read of it.
  IndexedMediaBrowserSource(
    List<RoomMediaIndex> indexes, {
    void Function(RoomMediaIndex index)? release,
    Event? Function(String roomId, MediaItem item)? eventOf,
  }) : _indexes = indexes,
       _release = release,
       _eventOf = eventOf {
    for (final index in _indexes) {
      index.addListener(_onIndexChanged);
    }
  }

  final List<RoomMediaIndex> _indexes;
  final void Function(RoomMediaIndex index)? _release;
  final Event? Function(String roomId, MediaItem item)? _eventOf;

  final Map<MediaKind, ValueNotifier<List<MediaItem>>> _notifiers = {};
  final Map<MediaKind, Future<void>> _loading = {};

  /// The rooms a read for a kind failed in. From then on they do not hold
  /// the horizon back, so one unreachable room cannot hide the others'
  /// media. Every [loadMore] tries them again, and what they bring later
  /// goes where it belongs in the list, even above its end.
  final Map<MediaKind, Set<RoomMediaIndex>> _detached = {};
  bool _disposed = false;

  ValueNotifier<List<MediaItem>> _notifier(MediaKind kind) =>
      _notifiers[kind] ??= ValueNotifier(_visible(kind));

  void _onIndexChanged(Set<MediaKind> changed) {
    if (_disposed) return;
    for (final kind in changed) {
      _notifiers[kind]?.value = _visible(kind);
    }
  }

  /// The rooms that still hold the list of [kind] back.
  Iterable<RoomMediaIndex> _pending(MediaKind kind) => _indexes.where(
    (index) =>
        index.hasMore(kind) && !(_detached[kind]?.contains(index) ?? false),
  );

  List<MediaItem> _visible(MediaKind kind) {
    if (_indexes.length == 1) return _indexes.single.items(kind);
    int? horizon;
    for (final index in _pending(kind)) {
      final watermark = index.watermark(kind);
      // A room nothing was read of could have items newer than any other.
      if (watermark == null) return const [];
      if (horizon == null || watermark > horizon) horizon = watermark;
    }
    return mergeNewestFirst([
      for (final index in _indexes) index.items(kind),
    ], horizon: horizon);
  }

  @override
  ValueListenable<List<MediaItem>> items(MediaKind kind) => _notifier(kind);

  @override
  bool hasMore(MediaKind kind) => _indexes.any((index) => index.hasMore(kind));

  @override
  Future<void> loadMore(MediaKind kind, {int pageSize = 60}) {
    if (_disposed) return Future.value();
    return _loading[kind] ??= _load(kind, pageSize).whenComplete(() {
      _loading.remove(kind);
    });
  }

  Future<void> _load(MediaKind kind, int pageSize) async {
    final start = _visible(kind).length;
    Object? firstError;
    StackTrace? firstStack;
    // Each detached room is tried once per call.
    final retry = [
      for (final index in _detached[kind] ?? const <RoomMediaIndex>{})
        if (index.hasMore(kind)) index,
    ];
    for (var reads = 1; !_disposed; reads++) {
      final pending = _pending(kind).toList();
      // Rooms nothing was read of go first and together. After that the
      // room read the least far back is the one that sets the horizon, so
      // reading it is what lets the list grow.
      final next = [
        for (final index in pending)
          if (index.watermark(kind) == null) index,
      ];
      if (next.isEmpty && pending.isNotEmpty) {
        next.add(
          pending.reduce(
            (a, b) => a.watermark(kind)! >= b.watermark(kind)! ? a : b,
          ),
        );
      }
      next.addAll(retry);
      retry.clear();
      if (next.isEmpty) break;
      await Future.wait([
        for (final index in next)
          index.loadNext(kind).catchError((Object error, StackTrace stack) {
            firstError ??= error;
            firstStack ??= stack;
            (_detached[kind] ??= {}).add(index);
          }),
      ]);
      if (_disposed) return;
      final grown = _visible(kind).length - start;
      if (grown >= pageSize || (grown > 0 && reads >= _readsPerPage)) break;
    }
    if (_disposed) return;
    final notifier = _notifier(kind);
    final visible = _visible(kind);
    // A room that was detached moves the horizon without its index
    // reporting a change.
    if (!listEquals(notifier.value, visible)) notifier.value = visible;
    final error = firstError;
    if (error != null && visible.length == start) {
      Error.throwWithStackTrace(error, firstStack ?? StackTrace.current);
    }
  }

  @override
  int? knownCount(MediaKind kind) {
    if (!_indexes.any((index) => index.hasLoaded(kind))) return null;
    var count = 0;
    for (final index in _indexes) {
      count += index.items(kind).length;
    }
    return count;
  }

  @override
  Future<List<MediaItem>> search(String query) async {
    final words = mediaSearchWords(query);
    if (words.isEmpty || _disposed) return const [];
    final results = await Future.wait([
      for (final index in _indexes) index.search(words),
    ]);
    if (_disposed) return const [];
    return mergeNewestFirst(results);
  }

  @override
  Event? eventFor(MediaItem item) => _eventOf?.call(item.roomId, item);

  @override
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    for (final index in _indexes) {
      index.removeListener(_onIndexChanged);
      _release?.call(index);
    }
    for (final notifier in _notifiers.values) {
      notifier.dispose();
    }
  }
}

/// The message of [item] in [room], rebuilt from what [index] read of it.
Event? _eventOf(Room room, RoomMediaIndex index, MediaItem item) {
  final raw = index.eventById(item.eventId);
  if (raw == null) return null;
  return Event(
    content: raw.content,
    type: EventTypes.Message,
    eventId: raw.eventId,
    senderId: raw.senderId,
    originServerTs: DateTime.fromMillisecondsSinceEpoch(raw.timestamp),
    room: room,
  );
}

IndexedMediaBrowserSource _sourceOf(List<Room> rooms) {
  // A room listed twice would be read twice.
  final byId = {for (final room in rooms) room.id: room};
  final cache = MediaIndexCache.forClient(rooms.first.client);
  final indexes = {
    for (final room in byId.values) room.id: cache.acquire(room),
  };
  return IndexedMediaBrowserSource(
    indexes.values.toList(),
    release: cache.release,
    eventOf: (roomId, item) {
      final room = byId[roomId];
      final index = indexes[roomId];
      return room == null || index == null ? null : _eventOf(room, index, item);
    },
  );
}

/// The media of one room. See [MediaBrowserSource.room].
MediaBrowserSource roomMediaBrowserSource(Room room) => _sourceOf([room]);

/// The media of a linked chat. See [MediaBrowserSource.conversation].
MediaBrowserSource conversationMediaBrowserSource(MergedContact contact) =>
    _sourceOf(contact.rooms);
