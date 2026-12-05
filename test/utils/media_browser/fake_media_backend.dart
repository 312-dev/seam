// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';

import 'package:fluffychat/utils/media_browser/media_classifier.dart';
import 'package:fluffychat/utils/media_browser/room_media_index.dart';

RawMediaEvent imageEvent(String id, int ts, {String sender = '@a:x'}) =>
    RawMediaEvent(
      eventId: id,
      senderId: sender,
      timestamp: ts,
      content: {
        'msgtype': 'm.image',
        'body': '$id.jpg',
        'url': 'mxc://x/$id',
        'info': {'w': 800, 'h': 600, 'size': 1234, 'mimetype': 'image/jpeg'},
      },
    );

RawMediaEvent videoEvent(String id, int ts) => RawMediaEvent(
  eventId: id,
  senderId: '@a:x',
  timestamp: ts,
  content: {
    'msgtype': 'm.video',
    'body': '$id.mp4',
    'url': 'mxc://x/$id',
    'info': {'duration': 8000, 'thumbnail_url': 'mxc://x/${id}_t'},
  },
);

RawMediaEvent textEvent(String id, int ts, String body) => RawMediaEvent(
  eventId: id,
  senderId: '@a:x',
  timestamp: ts,
  content: {'msgtype': 'm.text', 'body': body},
);

/// Whether [event] belongs to [stream], as the server's filter and the
/// database query decide it.
bool inStream(RawMediaEvent event, MediaEventStream stream) {
  final attachment = attachmentMessageTypes.contains(event.content['msgtype']);
  return switch (stream) {
    MediaEventStream.attachments => attachment,
    MediaEventStream.text => !attachment,
    MediaEventStream.all => true,
  };
}

/// A room's events held in two lists: [local], the ones stored on the
/// device, and [server], the older ones only the homeserver has.
class FakeMediaBackend implements RoomMediaBackend {
  FakeMediaBackend({
    List<RawMediaEvent> local = const [],
    List<RawMediaEvent> server = const [],
    this.encrypted = false,
    this.hasLocal = true,
  }) : local = [...local]..sort(_newestFirst),
       server = [...server]..sort(_newestFirst);

  static int _newestFirst(RawMediaEvent a, RawMediaEvent b) {
    final byTime = b.timestamp.compareTo(a.timestamp);
    return byTime != 0 ? byTime : b.eventId.compareTo(a.eventId);
  }

  final List<RawMediaEvent> local;
  final List<RawMediaEvent> server;

  @override
  final bool encrypted;
  @override
  final bool hasLocal;

  /// The server's token for "just before the stored events".
  @override
  String? historyToken = 'start';

  int localCalls = 0;
  int serverCalls = 0;
  int searchCalls = 0;
  final List<String?> serverTokens = [];

  /// While set, server pages wait for it.
  Completer<void>? gate;

  /// While set, server pages throw it.
  Object? failure;

  @override
  Future<List<RawMediaEvent>> localPage(
    MediaEventStream stream, {
    int? beforeTimestamp,
    String? beforeEventId,
    required int limit,
  }) async {
    localCalls++;
    return local
        .where((event) => inStream(event, stream))
        .where(
          (event) =>
              beforeTimestamp == null ||
              event.timestamp < beforeTimestamp ||
              (event.timestamp == beforeTimestamp &&
                  event.eventId.compareTo(beforeEventId!) < 0),
        )
        .take(limit)
        .toList();
  }

  @override
  Future<MediaEventPage> serverPage(
    MediaEventStream stream, {
    String? from,
    required int limit,
  }) async {
    serverCalls++;
    serverTokens.add(from);
    await gate?.future;
    final failure = this.failure;
    if (failure != null) throw failure;
    // Without a token the server starts at the newest event, which
    // includes the ones the device has stored.
    final all = [
      if (from == null) ...local,
      ...server,
    ].where((event) => inStream(event, stream)).toList()..sort(_newestFirst);
    final offset = from == null || from == 'start' ? 0 : int.parse(from);
    final end = offset + limit;
    return MediaEventPage(
      all.skip(offset).take(limit).toList(),
      end >= all.length ? null : '$end',
    );
  }

  @override
  Future<List<RawMediaEvent>> localSearch(
    List<String> words, {
    required int limit,
  }) async {
    searchCalls++;
    return local
        .where((event) {
          final text = '${event.content['body']}'.toLowerCase();
          return words.every(text.contains);
        })
        .take(limit)
        .toList();
  }
}
