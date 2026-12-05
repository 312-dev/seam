// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:fluffychat/utils/chat_categories/sent_counts.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:matrix/matrix.dart';

import '../../pages/chat_list/chat_list_fakes.dart';

void main() {
  late FakeChatListClient client;
  late FakeChatListRoom room;
  late List<Event> history;
  late int reads;
  late SentCounts counts;

  Event event(
    String id, {
    String sender = '@me:x',
    String type = EventTypes.Message,
  }) => Event(
    content: {'msgtype': 'm.text', 'body': id},
    type: type,
    eventId: id,
    senderId: sender,
    originServerTs: DateTime(2026, 12, 1),
    room: room,
  );

  SyncUpdate syncOf(List<MatrixEvent> events) => SyncUpdate(
    nextBatch: 'next',
    rooms: RoomsUpdate(
      join: {
        room.id: JoinedRoomUpdate(timeline: TimelineUpdate(events: events)),
      },
    ),
  );

  setUp(() async {
    client = await setUpFakeChatList('sent counts test');
    room = addFakeChat(client, '!shop:x', '55504', partner: '@gm_55504:x');
    history = [];
    reads = 0;
    counts = SentCounts(
      client,
      history: (room) async {
        reads++;
        return history;
      },
    );
  });

  tearDown(() {
    counts.dispose();
    return tearDownFakeChatList(client);
  });

  test('is unknown until the history is read', () async {
    expect(counts.of(room), isNull);
    await counts.ready(room);
    expect(counts.of(room), 0);
  });

  test('counts the user\'s messages in the stored history', () async {
    history = [
      event('a'),
      event('b', sender: '@gm_55504:x'),
      event('c', type: EventTypes.Encrypted),
      event('d', type: EventTypes.Reaction),
    ];
    await counts.ready(room);
    expect(counts.of(room), 2);
  });

  test('reads the history once', () async {
    await counts.ready(room);
    counts.of(room);
    await counts.ready(room);
    expect(reads, 1);
  });

  test('a message the user sends adds one and tells listeners', () async {
    history = [event('a'), event('b')];
    await counts.ready(room);
    var told = 0;
    counts.addListener(() => told++);
    counts.observe(syncOf([event('c'), event('d', sender: '@gm_55504:x')]));
    expect(counts.of(room), 3);
    expect(told, 1);
  });

  test(
    'a sync before the history is read leaves the count to the read',
    () async {
      history = [event('a')];
      counts.observe(syncOf([event('a')]));
      await counts.ready(room);
      expect(counts.of(room), 1);
    },
  );

  test('a sync of other people\'s messages tells no one', () async {
    await counts.ready(room);
    var told = 0;
    counts.addListener(() => told++);
    counts.observe(syncOf([event('x', sender: '@gm_55504:x')]));
    expect(told, 0);
  });
}
