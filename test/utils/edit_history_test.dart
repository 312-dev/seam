// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

// ignore_for_file: implementation_imports, depend_on_referenced_packages

import 'package:fluffychat/utils/edit_history.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:matrix/matrix.dart';
import 'package:matrix/src/models/timeline_chunk.dart';

import 'message_search/search_test_client.dart';

const _sender = '@alice:example.org';

void main() {
  late Client client;
  late Room room;

  setUpAll(() async {
    client = await createSearchTestClient();
    room = client.rooms.firstWhere((room) => !room.isSpace);
  });

  Event original(String body, {int ts = 1000, Map<String, Object?>? extra}) =>
      Event(
        content: {'msgtype': 'm.text', 'body': body, ...?extra},
        type: EventTypes.Message,
        eventId: r'$orig',
        senderId: _sender,
        originServerTs: DateTime.fromMillisecondsSinceEpoch(ts),
        room: room,
      );

  /// An m.replace of `$orig`; with [bare] its new content is left out, as a
  /// client that only sends the fallback does.
  Event edit(
    String id,
    String body, {
    required int ts,
    String sender = _sender,
    bool bare = false,
    Map<String, Object?>? newContent,
    bool redacted = false,
  }) => Event(
    content: {
      'msgtype': 'm.text',
      'body': '* $body',
      if (!bare)
        'm.new_content': newContent ?? {'msgtype': 'm.text', 'body': body},
      'm.relates_to': {
        'rel_type': RelationshipTypes.edit,
        'event_id': r'$orig',
      },
    },
    type: EventTypes.Message,
    eventId: id,
    senderId: sender,
    originServerTs: DateTime.fromMillisecondsSinceEpoch(ts),
    room: room,
    unsigned: redacted
        ? {
            'redacted_because': {
              'type': 'm.room.redaction',
              'content': <String, Object?>{},
              'sender': _sender,
              'event_id': '\$r',
              'origin_server_ts': 1,
            },
          }
        : null,
  );

  List<String> bodies(EditHistory h) =>
      h.earlier.map((v) => v.event.content['body'] as String).toList();

  test('an original and two edits: earlier versions oldest first', () {
    final history = EditHistory.of(original('Lets do 7', ts: 1000), [
      // Out of order on purpose.
      edit(r'$e2', 'Lets do 7:30 on Clark', ts: 3000),
      edit(r'$e1', 'Lets do 7:30', ts: 2000),
    ]);
    expect(bodies(history), ['Lets do 7', 'Lets do 7:30']);
    expect(history.earlier.map((v) => v.kind), [
      EditVersionKind.original,
      EditVersionKind.edited,
    ]);
    expect(history.earlier.map((v) => v.time.millisecondsSinceEpoch), [
      1000,
      2000,
    ]);
    expect(history.currentTime.millisecondsSinceEpoch, 3000);
    expect(history.isEmpty, isFalse);
  });

  test('the "* " fallback is stripped when there is no new content', () {
    final history = EditHistory.of(original('one'), [
      edit(r'$e1', 'two', ts: 2000, bare: true),
      edit(r'$e2', 'three', ts: 3000),
    ]);
    expect(bodies(history), ['one', 'two']);
  });

  test('a redacted edit is skipped', () {
    final history = EditHistory.of(original('one'), [
      edit(r'$e1', 'two', ts: 2000, redacted: true),
      edit(r'$e2', 'three', ts: 3000),
    ]);
    expect(bodies(history), ['one']);
    expect(history.currentTime.millisecondsSinceEpoch, 3000);
  });

  test('an edit by someone else is not a version', () {
    final history = EditHistory.of(original('one'), [
      edit(r'$e1', 'hijack', ts: 2000, sender: '@mallory:example.org'),
    ]);
    expect(history.isEmpty, isTrue);
  });

  test('an unedited message has no history', () {
    final history = EditHistory.of(original('one'), const []);
    expect(history.isEmpty, isTrue);
    expect(history.currentTime.millisecondsSinceEpoch, 1000);
  });

  test('an edit that leaves the text alone is not a version of its own', () {
    final history = EditHistory.of(original('one'), [
      edit(r'$e1', 'one', ts: 2000),
      edit(r'$e2', 'two', ts: 3000),
    ]);
    expect(bodies(history), ['one']);
  });

  test('a caption edit shows its caption versions, a media-only edit none', () {
    final photo = original(
      'caption one',
      extra: {
        'msgtype': 'm.image',
        'filename': 'a.jpg',
        'url': 'mxc://example.org/a',
      },
    );
    Event captionEdit(String id, String? caption, String url, int ts) => edit(
      id,
      caption ?? 'a.jpg',
      ts: ts,
      newContent: {
        'msgtype': 'm.image',
        'body': caption ?? 'a.jpg',
        'filename': 'a.jpg',
        'url': url,
      },
    );
    final captions = EditHistory.of(photo, [
      captionEdit(r'$e1', 'caption two', 'mxc://example.org/a', 2000),
    ]);
    expect(bodies(captions), ['caption one']);
    // The version keeps the media, so it renders as the same photo.
    expect(captions.earlier.single.event.content['url'], 'mxc://example.org/a');

    final mediaOnly = EditHistory.of(photo, [
      captionEdit(r'$e1', 'caption one', 'mxc://example.org/b', 2000),
    ]);
    expect(mediaOnly.isEmpty, isTrue);
  });

  test('loadEditHistory reads the edits the timeline has', () async {
    final orig = original('one');
    final timeline = Timeline(
      room: room,
      chunk: TimelineChunk(events: [orig]),
    )..addAggregatedEvent(edit(r'$e1', 'two', ts: 2000));
    final history = await loadEditHistory(orig, timeline);
    expect(bodies(history), ['one']);
  });

  test('loadEditHistory fetches edits the timeline lacks', () async {
    final orig = original('one');
    final timeline = Timeline(
      room: room,
      chunk: TimelineChunk(events: [orig]),
    )..addAggregatedEvent(edit(r'$e2', 'three', ts: 3000));
    FakeMatrixApi
            .currentApi!
            .api['GET']!['/client/v1/rooms/${Uri.encodeComponent(room.id)}'
            '/relations/${Uri.encodeComponent(r'$orig')}/m.replace?limit=50'] =
        (_) => {
          'chunk': [
            for (final e in [
              edit(r'$e1', 'two', ts: 2000),
              edit(r'$e2', 'three', ts: 3000),
            ])
              {...e.toJson(), 'room_id': room.id},
          ],
        };
    final history = await loadEditHistory(orig, timeline);
    expect(bodies(history), ['one', 'two']);
    expect(history.currentTime.millisecondsSinceEpoch, 3000);
  });

  test(
    'loadEditHistory keeps what the timeline has when the fetch fails',
    () async {
      final orig = original('one');
      final timeline = Timeline(
        room: room,
        chunk: TimelineChunk(events: [orig]),
      )..addAggregatedEvent(edit(r'$e1', 'two', ts: 2000));
      FakeMatrixApi
              .currentApi!
              .api['GET']!['/client/v1/rooms/${Uri.encodeComponent(room.id)}'
              '/relations/${Uri.encodeComponent(r'$orig')}/m.replace?limit=50'] =
          (_) => {'errcode': 'M_UNKNOWN', 'error': 'boom'};
      final history = await loadEditHistory(orig, timeline);
      expect(bodies(history), ['one']);
    },
  );
}
