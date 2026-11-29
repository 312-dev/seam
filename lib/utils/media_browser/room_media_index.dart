// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';
import 'dart:collection';

import 'media_browser_source.dart';
import 'media_classifier.dart';
import 'media_merge.dart';

/// A sequence of a room's events the media browser pages through, newest
/// first. Which ones a room has depends on whether it is encrypted, because
/// the server can only tell attachments from text where it can read them.
enum MediaEventStream {
  /// Messages with an attachment: images, videos, audio and files.
  attachments([.image, .video, .audio, .file]),

  /// Messages without one: the source of links and locations.
  text([.link, .location]),

  /// Every message, in a room where the server cannot tell the two apart.
  all(MediaKind.values);

  const MediaEventStream(this.kinds);

  /// The kinds of item the stream's events turn into.
  final List<MediaKind> kinds;
}

/// One page of a room's events from the server.
class MediaEventPage {
  final List<RawMediaEvent> events;

  /// The token the next page starts from, or null at the start of the room.
  final String? next;

  const MediaEventPage(this.events, this.next);
}

/// Where a [RoomMediaIndex] reads a room's events from: the events the SDK
/// stored on the device, and the homeserver for everything older.
abstract class RoomMediaBackend {
  /// Whether the server cannot read the room's messages, which leaves one
  /// stream ([MediaEventStream.all]) and not two.
  bool get encrypted;

  /// Whether [localPage] can be asked.
  bool get hasLocal;

  /// The token for the events just before the oldest stored one, as the
  /// room has it now. Null when the room does not know one.
  String? get historyToken;

  /// Up to [limit] stored events of [stream], newest first, older than the
  /// event with [beforeTimestamp] and [beforeEventId] (the last one of the
  /// page before). Fewer than [limit] means there are no more.
  Future<List<RawMediaEvent>> localPage(
    MediaEventStream stream, {
    int? beforeTimestamp,
    String? beforeEventId,
    required int limit,
  });

  /// One page of [stream] from the server, going back from [from], or from
  /// the newest event when it is null.
  Future<MediaEventPage> serverPage(
    MediaEventStream stream, {
    String? from,
    required int limit,
  });

  /// The stored events of every stream that contain all of [words] in
  /// their text, file name or address, newest first.
  Future<List<RawMediaEvent>> localSearch(
    List<String> words, {
    required int limit,
  });
}

enum _Phase { local, server, done }

class _StreamState {
  _StreamState(this.stream);

  final MediaEventStream stream;
  _Phase? phase;
  int? beforeTimestamp;
  String? beforeEventId;
  String? token;

  /// The timestamp of the oldest event read so far. Every event of the
  /// stream that is newer is in the index.
  int? watermark;
  Future<void>? inFlight;
}

/// The media of one room, found page by page and kept sorted.
///
/// The index reads the room's events in up to two streams (see
/// [MediaEventStream]), each first from the device and then from the
/// server, and turns what it reads into [MediaItem]s. It keeps the items
/// and the content of their events, and nothing of the messages that hold
/// no media. It knows no widgets and no client, so several sources can
/// share one and it can outlive them in the [MediaIndexCache].
class RoomMediaIndex {
  RoomMediaIndex({
    required this.roomId,
    required this.backend,
    this.networkId,
    this.localPageSize = 200,
    this.attachmentPageSize = 100,
    this.textPageSize = 250,
  }) : _streams = backend.encrypted
           ? {MediaEventStream.all: _StreamState(MediaEventStream.all)}
           : {
               MediaEventStream.attachments: _StreamState(
                 MediaEventStream.attachments,
               ),
               MediaEventStream.text: _StreamState(MediaEventStream.text),
             };

  final String roomId;
  final String? networkId;
  final RoomMediaBackend backend;

  /// How many stored events one database query returns.
  final int localPageSize;

  /// How many events one server request for attachments asks for. Every
  /// one of them is an item, so a page is about a screen and a half of a
  /// four-column grid.
  final int attachmentPageSize;

  /// How many events one server request asks for in a stream where most
  /// events hold nothing to list (text messages, or all messages of an
  /// encrypted room).
  final int textPageSize;

  final Map<MediaEventStream, _StreamState> _streams;
  final Map<MediaKind, List<MediaItem>> _items = {};
  final Set<String> _ids = {};
  final Map<String, RawMediaEvent> _events = {};

  /// The events of the last search that are not in the index, so a result
  /// can be opened like any other item.
  Map<String, RawMediaEvent> _searchEvents = const {};
  final List<void Function(Set<MediaKind> changed)> _listeners = [];

  /// How many server requests the index has made, for tests and the
  /// numbers in docs/media-browser.md.
  int serverRequests = 0;

  /// How many database queries the index has made.
  int localQueries = 0;

  _StreamState _streamOf(MediaKind kind) =>
      _streams.values.firstWhere((state) => state.stream.kinds.contains(kind));

  /// The items of [kind] found so far, newest first. The list is replaced,
  /// never changed, when items are added or removed.
  List<MediaItem> items(MediaKind kind) => _items[kind] ?? const [];

  /// How many items the index holds.
  int get itemCount => _ids.length;

  /// Whether older items of [kind] may exist that the index has not read.
  bool hasMore(MediaKind kind) => _streamOf(kind).phase != _Phase.done;

  /// Whether anything was read for [kind] yet.
  bool hasLoaded(MediaKind kind) => _streamOf(kind).phase != null;

  /// The timestamp down to which every item of [kind] is in the index, or
  /// null before the first page. Meaningless once [hasMore] is false, when
  /// all of them are.
  int? watermark(MediaKind kind) => _streamOf(kind).watermark;

  /// The event [eventId] as it was read, when it holds an item of the index
  /// or of the last search.
  RawMediaEvent? eventById(String eventId) =>
      _events[eventId] ?? _searchEvents[eventId];

  void addListener(void Function(Set<MediaKind> changed) listener) =>
      _listeners.add(listener);

  void removeListener(void Function(Set<MediaKind> changed) listener) =>
      _listeners.remove(listener);

  bool get hasListeners => _listeners.isNotEmpty;

  /// Reads the next page of the stream [kind] comes from. Calls made while
  /// a page of that stream is being read share that read, whichever kind
  /// they ask for. Throws what the backend throws, and the next call tries
  /// the same page again.
  Future<void> loadNext(MediaKind kind) {
    final state = _streamOf(kind);
    if (state.phase == _Phase.done) return Future.value();
    return state.inFlight ??= _step(state).whenComplete(() {
      state.inFlight = null;
    });
  }

  Future<void> _step(_StreamState state) async {
    if (state.phase == null) {
      // Read before the first query: events stored after this are then
      // read twice at worst, and an event read twice is listed once.
      state.token = backend.historyToken;
      state.phase = backend.hasLocal ? _Phase.local : _Phase.server;
    }
    if (state.phase == _Phase.local) {
      localQueries++;
      final events = await backend.localPage(
        state.stream,
        beforeTimestamp: state.beforeTimestamp,
        beforeEventId: state.beforeEventId,
        limit: localPageSize,
      );
      if (events.isNotEmpty) {
        state.beforeTimestamp = events.last.timestamp;
        state.beforeEventId = events.last.eventId;
      }
      if (events.length < localPageSize) state.phase = _Phase.server;
      await _add(state, events);
      // A page that listed something is progress enough for one step.
      // An empty one goes on to the server, so a room with nothing stored
      // does not need a second call to show anything.
      if (events.isNotEmpty || state.phase != _Phase.server) return;
    }
    if (state.phase == _Phase.server) {
      serverRequests++;
      final from = state.token;
      final page = await backend.serverPage(
        state.stream,
        from: from,
        limit: state.stream == MediaEventStream.attachments
            ? attachmentPageSize
            : textPageSize,
      );
      // No token, or the one that was sent: there is nothing before this.
      if (page.next == null || page.next == from) {
        state.phase = _Phase.done;
      } else {
        state.token = page.next;
      }
      await _add(state, page.events, exhausted: state.phase == _Phase.done);
    }
  }

  Future<void> _add(
    _StreamState state,
    List<RawMediaEvent> events, {
    bool exhausted = false,
  }) async {
    for (final event in events) {
      final watermark = state.watermark;
      if (watermark == null || event.timestamp < watermark) {
        state.watermark = event.timestamp;
      }
    }
    final fresh = [
      for (final event in events)
        if (!_events.containsKey(event.eventId)) event,
    ];
    final withText = <RawMediaEvent>[];
    final texts = <String>[];
    for (final event in fresh) {
      final text = linkTextOf(event);
      if (text == null) continue;
      withText.add(event);
      texts.add(text);
    }
    final linkLists = await extractLinksOfAll(texts);
    final links = <String, List<String>>{
      for (var i = 0; i < withText.length; i++)
        withText[i].eventId: linkLists[i],
    };
    final changed = _insert(fresh, links);
    // The end of a stream changes hasMore and the horizon of a merged
    // list, so it is reported for every kind of the stream.
    if (exhausted) changed.addAll(state.stream.kinds);
    _notify(changed);
  }

  Set<MediaKind> _insert(
    List<RawMediaEvent> events, [
    Map<String, List<String>> links = const {},
  ]) {
    final added = <MediaKind, List<MediaItem>>{};
    for (final event in events) {
      if (_events.containsKey(event.eventId)) continue;
      final items = classifyMediaEvent(
        event,
        roomId: roomId,
        networkId: networkId,
        links: links[event.eventId],
      );
      if (items.isEmpty) continue;
      _events[event.eventId] = event;
      for (final item in items) {
        if (_ids.add(item.id)) (added[item.kind] ??= []).add(item);
      }
    }
    for (final MapEntry(key: kind, value: items) in added.entries) {
      items.sort(compareNewestFirst);
      final current = _items[kind];
      _items[kind] = UnmodifiableListView(
        current == null || current.isEmpty
            ? items
            // Older than everything listed, as a page of history is: it
            // goes at the end without comparing the items before it.
            : compareNewestFirst(current.last, items.first) < 0
            ? [...current, ...items]
            : mergeNewestFirst([current, items]),
      );
    }
    return added.keys.toSet();
  }

  /// Lists a message that just arrived.
  void addLive(RawMediaEvent event) => _notify(_insert([event]));

  /// Takes the items of [eventId] out, as when the message is deleted.
  void remove(String eventId) {
    if (_events.remove(eventId) == null) return;
    final changed = <MediaKind>{};
    for (final MapEntry(key: kind, value: items) in _items.entries.toList()) {
      if (!items.any((item) => item.eventId == eventId)) continue;
      for (final item in items) {
        if (item.eventId == eventId) _ids.remove(item.id);
      }
      _items[kind] = UnmodifiableListView([
        for (final item in items)
          if (item.eventId != eventId) item,
      ]);
      changed.add(kind);
    }
    _notify(changed);
  }

  /// The stored and the loaded items that contain all of [words] (lower
  /// case), newest first. Stored events found here are not added to the
  /// index, since they are not the next page of anything.
  Future<List<MediaItem>> search(List<String> words, {int limit = 200}) async {
    final found = <MediaItem>{};
    for (final items in _items.values) {
      for (final item in items) {
        if (mediaItemMatches(item, words)) found.add(item);
      }
    }
    if (backend.hasLocal) {
      localQueries++;
      final searchEvents = <String, RawMediaEvent>{};
      for (final event in await backend.localSearch(words, limit: limit)) {
        for (final item in classifyMediaEvent(
          event,
          roomId: roomId,
          networkId: networkId,
        )) {
          // The query is wider than the fields an item has (it reads the
          // whole preview list, keys included), so the item decides.
          if (!mediaItemMatches(item, words)) continue;
          found.add(item);
          if (!_events.containsKey(event.eventId)) {
            searchEvents[event.eventId] = event;
          }
        }
      }
      _searchEvents = searchEvents;
    }
    return found.toList()..sort(compareNewestFirst);
  }

  void _notify(Set<MediaKind> changed) {
    if (changed.isEmpty) return;
    for (final listener in _listeners.toList()) {
      listener(changed);
    }
  }
}

/// The words of a search, lower case, or an empty list for a blank query.
List<String> mediaSearchWords(String query) => [
  for (final word in query.toLowerCase().split(RegExp(r'\s+')))
    if (word.isNotEmpty) word,
];

/// Whether [item]'s file name, title, address or caption contains every one
/// of [words], which are lower case.
bool mediaItemMatches(MediaItem item, List<String> words) {
  final text = [
    ?item.fileName,
    ?item.title,
    ?item.url?.toString(),
    ?item.caption,
  ].join('\n').toLowerCase();
  return words.every(text.contains);
}
