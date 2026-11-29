// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:convert';

import 'package:matrix/matrix.dart' hide MediaKind;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'media_classifier.dart';
import 'room_media_index.dart';

/// The filter a `/messages` request for [stream] is sent with, as JSON.
///
/// The server keeps a flag per event for "the content has a `url`", which
/// is what `contains_url` asks for, so it answers the attachments stream
/// with attachments only and the text stream without them. It cannot read
/// encrypted events, so for [MediaEventStream.all] it is asked for every
/// message, encrypted or not, and the client sorts them out.
///
/// The SDK's `StateFilter` is its class for the specification's
/// `RoomEventFilter` with all of its fields.
String mediaEventFilter(MediaEventStream stream) => jsonEncode(
  switch (stream) {
    MediaEventStream.attachments => StateFilter(
      types: [EventTypes.Message],
      containsUrl: true,
    ),
    MediaEventStream.text => StateFilter(
      types: [EventTypes.Message],
      containsUrl: false,
    ),
    MediaEventStream.all => StateFilter(
      types: [EventTypes.Message, EventTypes.Encrypted],
    ),
  }.toJson(),
);

/// `GET /rooms/{roomId}/messages`, as [Client.getRoomEvents] offers it.
typedef RoomEventsCall =
    Future<GetRoomEventsResponse> Function(
      String roomId,
      Direction dir, {
      String? from,
      String? to,
      int? limit,
      String? filter,
    });

/// Pages through a room's history on the homeserver with a filter, so only
/// the events of one [MediaEventStream] are sent.
class ServerMediaPager {
  ServerMediaPager(this.roomId, this._call, {this.decrypt});

  final String roomId;
  final RoomEventsCall _call;

  /// Decrypts an `m.room.encrypted` event, or returns it as it is when
  /// that is not possible. Null where nothing is encrypted.
  final Future<MatrixEvent> Function(MatrixEvent event)? decrypt;

  Future<MediaEventPage> page(
    MediaEventStream stream, {
    String? from,
    required int limit,
  }) async {
    final response = await _call(
      roomId,
      Direction.b,
      from: from,
      limit: limit,
      filter: mediaEventFilter(stream),
    );
    final events = <RawMediaEvent>[];
    for (var event in response.chunk) {
      final decrypt = this.decrypt;
      if (event.type == EventTypes.Encrypted && decrypt != null) {
        event = await decrypt(event);
      }
      if (event.type != EventTypes.Message) continue;
      if (event.unsigned?['redacted_because'] != null) continue;
      events.add(
        RawMediaEvent(
          eventId: event.eventId,
          senderId: event.senderId,
          timestamp: event.originServerTs.millisecondsSinceEpoch,
          content: event.content,
        ),
      );
    }
    return MediaEventPage(events, response.end);
  }
}

/// Reads media events from the table the SDK stores timeline events in
/// (`box_events`: the key is `roomId|eventId`, the value the event's JSON,
/// decrypted where the room is encrypted).
///
/// The rows are filtered and ordered inside SQLite on sqflite's background
/// isolate, and only the content of the matching ones is decoded in Dart.
/// The key range confines a query to the rows of its room.
class LocalMediaStore {
  LocalMediaStore(this._database);

  final Database _database;

  static const _type = "json_extract(v, '\$.type')";
  static const _msgtype = "json_extract(v, '\$.content.msgtype')";
  static const _body = "json_extract(v, '\$.content.body')";
  static const _timestamp = "json_extract(v, '\$.origin_server_ts')";
  static const _eventId = "json_extract(v, '\$.event_id')";

  static const _isAttachment =
      "$_msgtype IN ('m.image', 'm.video', 'm.audio', 'm.file')";
  static const _isText =
      "($_msgtype = 'm.location' OR "
      "($_msgtype IN ('m.text', 'm.notice', 'm.emote') "
      "AND $_body LIKE '%://%'))";

  static String _streamCondition(MediaEventStream stream) => switch (stream) {
    MediaEventStream.attachments => _isAttachment,
    MediaEventStream.text => _isText,
    MediaEventStream.all => '($_isAttachment OR $_isText)',
  };

  /// Rows of the room that are messages the server has, not deleted. A
  /// message still being sent is left out: its ID changes once it is sent.
  static const _from =
      'FROM box_events WHERE k >= ? AND k < ? '
      "AND $_type = 'm.room.message' "
      "AND json_extract(v, '\$.unsigned.redacted_because') IS NULL "
      "AND COALESCE(json_extract(v, '\$.status'), 2) >= 1 ";

  static const _columns =
      'SELECT $_eventId AS event_id, '
      "json_extract(v, '\$.sender') AS sender, "
      '$_timestamp AS ts, '
      "json_extract(v, '\$.content') AS content ";

  /// The bounds of the keys of [roomId]'s rows: `}` is the character after
  /// the `|` that ends the room ID in a key.
  static List<Object?> _keyRange(String roomId) => ['$roomId|', '$roomId}'];

  Future<List<RawMediaEvent>> page(
    String roomId,
    MediaEventStream stream, {
    int? beforeTimestamp,
    String? beforeEventId,
    required int limit,
  }) async {
    final before = beforeTimestamp != null && beforeEventId != null;
    final rows = await _database.rawQuery(
      '$_columns$_from'
      'AND ${_streamCondition(stream)} '
      '${before ? 'AND ($_timestamp < ? OR ($_timestamp = ? AND $_eventId < ?)) ' : ''}'
      'ORDER BY ts DESC, event_id DESC LIMIT ?',
      [
        ..._keyRange(roomId),
        if (before) ...[beforeTimestamp, beforeTimestamp, beforeEventId],
        limit,
      ],
    );
    return _events(rows);
  }

  Future<List<RawMediaEvent>> search(
    String roomId,
    List<String> words, {
    required int limit,
  }) async {
    if (words.isEmpty) return const [];
    // What a word can be found in: the text or caption, the file name and
    // the previews a bridge attached (their titles and addresses).
    const haystack =
        "(COALESCE($_body, '') || ' ' || "
        "COALESCE(json_extract(v, '\$.content.filename'), '') || ' ' || "
        "COALESCE(json_extract(v, '\$.content.\"com.beeper.linkpreviews\"'), ''))";
    final rows = await _database.rawQuery(
      '$_columns$_from'
      'AND ${_streamCondition(MediaEventStream.all)} '
      "${[for (final _ in words) "AND $haystack LIKE ? ESCAPE '\\' "].join()}"
      'ORDER BY ts DESC, event_id DESC LIMIT ?',
      [
        ..._keyRange(roomId),
        for (final word in words) '%${_escapeLike(word)}%',
        limit,
      ],
    );
    return _events(rows);
  }

  static String _escapeLike(String word) => word
      .replaceAll(r'\', r'\\')
      .replaceAll('%', r'\%')
      .replaceAll('_', r'\_');

  static List<RawMediaEvent> _events(List<Map<String, Object?>> rows) {
    final events = <RawMediaEvent>[];
    for (final row in rows) {
      final eventId = row['event_id'];
      final sender = row['sender'];
      final timestamp = row['ts'];
      final content = row['content'];
      if (eventId is! String ||
          sender is! String ||
          timestamp is! int ||
          content is! String) {
        continue;
      }
      final Object? decoded;
      try {
        decoded = jsonDecode(content);
      } on FormatException {
        continue;
      }
      if (decoded is! Map<String, Object?>) continue;
      events.add(
        RawMediaEvent(
          eventId: eventId,
          senderId: sender,
          timestamp: timestamp,
          content: decoded,
        ),
      );
    }
    return events;
  }
}

/// A room's events as the SDK's database and the room's homeserver have
/// them.
class MatrixRoomMediaBackend implements RoomMediaBackend {
  MatrixRoomMediaBackend(this.room)
    : _local = switch (room.client.database) {
        final MatrixSdkDatabase database when database.database != null =>
          LocalMediaStore(database.database!),
        _ => null,
      },
      encrypted = room.encrypted,
      _server = ServerMediaPager(
        room.id,
        room.client.getRoomEvents,
        decrypt: room.encrypted ? (event) => _decrypt(room, event) : null,
      );

  final Room room;
  final LocalMediaStore? _local;
  final ServerMediaPager _server;

  @override
  final bool encrypted;

  @override
  bool get hasLocal => _local != null;

  @override
  String? get historyToken => room.prev_batch;

  static Future<MatrixEvent> _decrypt(Room room, MatrixEvent event) async {
    final encryption = room.client.encryption;
    if (encryption == null) return event;
    return encryption.decryptRoomEvent(Event.fromMatrixEvent(event, room));
  }

  @override
  Future<List<RawMediaEvent>> localPage(
    MediaEventStream stream, {
    int? beforeTimestamp,
    String? beforeEventId,
    required int limit,
  }) => _local!.page(
    room.id,
    stream,
    beforeTimestamp: beforeTimestamp,
    beforeEventId: beforeEventId,
    limit: limit,
  );

  @override
  Future<MediaEventPage> serverPage(
    MediaEventStream stream, {
    String? from,
    required int limit,
  }) => _server.page(stream, from: from, limit: limit);

  @override
  Future<List<RawMediaEvent>> localSearch(
    List<String> words, {
    required int limit,
  }) => _local!.search(room.id, words, limit: limit);
}
