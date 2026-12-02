// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:fluffychat/utils/chat_visibility.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:matrix/matrix.dart';

import '../pages/chat_list/chat_list_fakes.dart';

void main() {
  late FakeChatListClient client;
  late FakeChatListRoom room;

  /// A text message in [room], from Sam unless [sender] says otherwise.
  Event message(
    String id,
    DateTime at, {
    String sender = '@sam:x',
    String type = EventTypes.Message,
    Map<String, Object?>? content,
  }) => Event(
    content: content ?? {'msgtype': 'm.text', 'body': 'hi $id'},
    type: type,
    eventId: id,
    senderId: sender,
    originServerTs: at,
    room: room,
  );

  setUp(() async {
    client = await setUpFakeChatList('chat visibility test');
    room = addFakeChat(client, '!sam:x', 'Sam Lee', partner: '@sam:x');
    room.lastEvent = message('\$e1', DateTime(2026, 3, 1, 12));
  });

  tearDown(() => tearDownFakeChatList(client));

  /// A sync whose timeline for [room] is [events], oldest first.
  SyncUpdate syncOf(List<MatrixEvent> events) => SyncUpdate(
    nextBatch: 'next',
    rooms: RoomsUpdate(
      join: {
        room.id: JoinedRoomUpdate(timeline: TimelineUpdate(events: events)),
      },
    ),
  );

  group('Archive', () {
    test('is private room account data naming the newest message', () async {
      await ChatVisibility.archive([room]);
      expect(client.roomAccountDataWrites, [
        '!sam:x dev.seam.archived {"event_id":"\$e1"}',
      ]);
      // No tag, which a bridge could carry to the other network.
      expect(room.calls, isEmpty);
      expect(room.isArchivedChat, isTrue);
      expect(room.isHiddenFromChatList, isTrue);
    });

    test('a fresh message brings the chat back', () async {
      await ChatVisibility.archive([room]);
      room.lastEvent = message('\$e2', DateTime(2026, 3, 1, 13));
      expect(room.isHiddenFromChatList, isFalse);
    });

    test('a message that arrives late with an older timestamp brings it '
        'back too, by the order events arrive in', () async {
      await ChatVisibility.archive([room]);
      // Synced after the marker, stamped an hour before it, as a bridge
      // that resynced a missed message stamps it with its remote time.
      final late = message('\$late', DateTime(2026, 3, 1, 11));
      room.lastEvent = late;
      expect(room.isHiddenFromChatList, isFalse);

      room.lastEvent = message('\$e1', DateTime(2026, 3, 1, 12));
      await ChatVisibilityWatcher(client).check(syncOf([late]));
      expect(client.roomAccountDataWrites.last, '!sam:x dev.seam.archived {}');
      expect(room.isHiddenFromChatList, isFalse);
    });

    test('an edit of the archived message, a reaction, a redaction or a '
        'bridge notice does not bring it back', () async {
      addFakeBridge(room, bot: '@telegrambot:x', network: 'Telegram');
      await ChatVisibility.archive([room]);
      final edit = message(
        '\$edit',
        DateTime(2026, 3, 1, 13),
        content: {
          'msgtype': 'm.text',
          'body': '* fixed',
          'm.relates_to': {'rel_type': 'm.replace', 'event_id': '\$e1'},
        },
      );
      final reaction = message(
        '\$react',
        DateTime(2026, 3, 1, 13),
        type: EventTypes.Reaction,
        content: {
          'm.relates_to': {
            'rel_type': 'm.annotation',
            'event_id': '\$e1',
            'key': '👍',
          },
        },
      );
      final redaction = message(
        '\$redact',
        DateTime(2026, 3, 1, 13),
        type: EventTypes.Redaction,
        content: {'redacts': '\$e1'},
      );
      final notice = message(
        '\$notice',
        DateTime(2026, 3, 1, 13),
        sender: '@telegrambot:x',
        content: {'msgtype': 'm.notice', 'body': 'Reconnected'},
      );
      room.lastEvent = edit;
      expect(room.isHiddenFromChatList, isTrue);
      room.lastEvent = notice;
      expect(room.isHiddenFromChatList, isTrue);
      await ChatVisibilityWatcher(
        client,
      ).check(syncOf([edit, reaction, redaction, notice]));
      expect(client.roomAccountDataWrites, hasLength(1));
      expect(room.isHiddenFromChatList, isTrue);
    });

    test('once a fresh message came the chat stays back, even when a bridge '
        'notice is the newest event after it', () async {
      addFakeBridge(room, bot: '@telegrambot:x', network: 'Telegram');
      await ChatVisibility.archive([room]);
      final fresh = message('\$e2', DateTime(2026, 3, 1, 13));
      final notice = message(
        '\$notice',
        DateTime(2026, 3, 1, 13, 1),
        sender: '@telegrambot:x',
        content: {'msgtype': 'm.notice', 'body': 'Message delivered late'},
      );
      room.lastEvent = notice;
      await ChatVisibilityWatcher(client).check(syncOf([fresh, notice]));
      expect(client.roomAccountDataWrites.last, '!sam:x dev.seam.archived {}');
      expect(room.isHiddenFromChatList, isFalse);
    });

    test('events before the marker in a sync do not bring it back', () async {
      await ChatVisibility.archive([room]);
      // A first sync on a new device lists the room's newest events, the
      // archived message among them.
      await ChatVisibilityWatcher(client).check(
        syncOf([
          message('\$e0', DateTime(2026, 3, 1, 11)),
          message('\$e1', DateTime(2026, 3, 1, 12)),
        ]),
      );
      expect(client.roomAccountDataWrites, hasLength(1));
      expect(room.isHiddenFromChatList, isTrue);
    });

    test('an archive set on another device hides the chat here, and its '
        'end shows it again', () async {
      await client.handleSync(
        SyncUpdate(
          nextBatch: 'b1',
          rooms: RoomsUpdate(
            join: {
              room.id: JoinedRoomUpdate(
                accountData: [
                  BasicEvent(
                    type: ChatVisibility.archivedType,
                    content: {'event_id': '\$e1'},
                  ),
                ],
              ),
            },
          ),
        ),
      );
      expect(room.isHiddenFromChatList, isTrue);
      await client.handleSync(
        SyncUpdate(
          nextBatch: 'b2',
          rooms: RoomsUpdate(
            join: {
              room.id: JoinedRoomUpdate(
                accountData: [
                  BasicEvent(type: ChatVisibility.archivedType, content: {}),
                ],
              ),
            },
          ),
        ),
      );
      expect(room.isHiddenFromChatList, isFalse);
      expect(client.roomAccountDataWrites, isEmpty);
    });

    test('unarchive ends it at once', () async {
      await ChatVisibility.archive([room]);
      await ChatVisibility.unarchive([room]);
      expect(client.roomAccountDataWrites.last, '!sam:x dev.seam.archived {}');
      expect(room.hasArchiveMarker, isFalse);
      expect(room.isHiddenFromChatList, isFalse);
    });
  });

  group('Delete for me', () {
    test('hides the history up to the newest message and the chat until a '
        'fresh message, which shows alone after the cut', () async {
      final older = message('\$e0', DateTime(2026, 3, 1, 11));
      final newest = message('\$e1', DateTime(2026, 3, 1, 12));
      await ChatVisibility.deleteForMe([room]);
      final ts = newest.originServerTs.millisecondsSinceEpoch;
      const cleared = '!sam:x dev.seam.cleared {"event_id":"\$e1"';
      expect(client.roomAccountDataWrites, [
        '$cleared,"origin_server_ts":$ts,"hidden":true}',
      ]);
      expect(room.isHiddenFromChatList, isTrue);
      // Message search leaves out what a timeline cannot place: by time.
      expect(room.clearedHides('\$e0', older.originServerTs), isTrue);
      expect(room.clearedHides('\$e1', newest.originServerTs), isTrue);
      expect(room.clearedHides('\$e2', DateTime(2026, 3, 1, 13)), isFalse);
      // A timeline lists the newest first.
      var cut = clearedCut([newest, older]);
      expect(cut.events, isEmpty);
      expect(cut.cut, isTrue);

      final fresh = message('\$e2', DateTime(2026, 3, 1, 13));
      room.lastEvent = fresh;
      expect(room.isHiddenFromChatList, isFalse);
      cut = clearedCut([fresh, newest, older]);
      expect(cut.events.map((e) => e.eventId), ['\$e2']);
      expect(cut.cut, isTrue);

      await ChatVisibilityWatcher(client).check(syncOf([fresh]));
      expect(
        client.roomAccountDataWrites.last,
        '$cleared,"origin_server_ts":$ts,"hidden":false}',
      );
      expect(room.clearedEventId, '\$e1');
      expect(room.isHiddenFromChatList, isFalse);
    });

    test('a timeline that has not reached the cut shows all it has', () {
      room.roomAccountData[ChatVisibility.clearedType] = BasicEvent(
        type: ChatVisibility.clearedType,
        content: {'event_id': '\$e1', 'hidden': false},
      );
      final cut = clearedCut([
        message('\$e3', DateTime(2026, 3, 1, 14)),
        message('\$e2', DateTime(2026, 3, 1, 13)),
      ]);
      expect(cut.events, hasLength(2));
      expect(cut.cut, isFalse);
    });

    test('deleting an archived chat ends its archive', () async {
      await ChatVisibility.archive([room]);
      await ChatVisibility.deleteForMe([room]);
      expect(room.hasArchiveMarker, isFalse);
      expect(room.isDeletedForMe, isTrue);
    });
  });

  group('Left portals', () {
    test('a bridged one-to-one chat is recorded with its bot and ghost', () {
      addFakeBridge(room, bot: '@telegrambot:x', network: 'Telegram');
      final portal = LeftPortals.portalOf(room)!;
      expect(portal.roomId, '!sam:x');
      expect(portal.bot, '@telegrambot:x');
      expect(portal.network, 'Telegram');
      expect(portal.ghost, '@sam:x');
      // A Matrix chat is not.
      final matrix = addFakeChat(client, '!m:x', 'Mo', partner: '@mo:x');
      expect(LeftPortals.portalOf(matrix), isNull);
    });

    test('match the person by ghost, phone or email on the same bridge, '
        'until the user is in a chat with them there again', () async {
      await LeftPortals.record(client, [
        const LeftPortal(
          roomId: '!old:x',
          bot: '@imessagebot:x',
          network: 'iMessage',
          ghost: '@imessage_quinn:x',
          identifiers: ['tel:+14045550101', 'mailto:quinn@example.com'],
        ),
      ]);
      LeftPortal? match({
        String bot = '@imessagebot:x',
        String? identifier,
        List<String> userIds = const [],
        List<String> phones = const [],
        List<String> emails = const [],
      }) => LeftPortals.matching(
        client,
        bot: bot,
        identifier: identifier,
        userIds: userIds,
        phones: phones,
        emails: emails,
      );
      expect(match(identifier: '+14045550101')?.roomId, '!old:x');
      expect(match(identifier: 'Quinn@Example.com')?.roomId, '!old:x');
      expect(match(userIds: ['@imessage_quinn:x'])?.roomId, '!old:x');
      expect(match(phones: ['+14045550101'])?.roomId, '!old:x');
      expect(match(identifier: '+14045550199'), isNull);
      expect(match(bot: '@gmessagesbot:x', identifier: '+14045550101'), isNull);

      final again = addFakeChat(
        client,
        '!new:x',
        'Quinn',
        partner: '@imessage_quinn:x',
      );
      addFakeBridge(again, bot: '@imessagebot:x');
      expect(match(identifier: '+14045550101'), isNull);
    });
  });
}
