// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:fluffychat/utils/backfill_alert.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:matrix/matrix.dart';

import 'message_search/search_test_client.dart';

void main() {
  final now = DateTime(2026, 11, 28, 12);
  const room = '!room:example.org';
  late BackfillDetector detector;

  setUp(() => detector = BackfillDetector());

  BackfillReason? classify(
    Duration age, {
    String roomId = room,
    DateTime? roomCreated,
    bool fromBridge = false,
    DateTime? at,
  }) => detector.classify(
    roomId: roomId,
    eventTime: (at ?? now).subtract(age),
    roomCreated: roomCreated,
    fromBridge: fromBridge,
    now: at ?? now,
  );

  group('an event from before the room was created', () {
    test('is backfill, for a bridge ghost or anyone', () {
      final created = now.subtract(const Duration(days: 2));
      const old = Duration(days: 30);
      expect(
        classify(old, roomCreated: created, fromBridge: true),
        BackfillReason.beforeRoomCreated,
      );
      expect(
        classify(old, roomCreated: created),
        BackfillReason.beforeRoomCreated,
      );
    });

    test('is backfill however long ago the room was made', () {
      // The (312) case: a room made this morning holding a year of texts.
      final created = now.subtract(const Duration(hours: 3));
      expect(
        classify(const Duration(days: 220), roomCreated: created),
        BackfillReason.beforeRoomCreated,
      );
    });

    test('is not claimed for an event after it', () {
      final created = now.subtract(const Duration(hours: 3));
      expect(classify(const Duration(minutes: 20), roomCreated: created), isNull);
      expect(classify(Duration.zero, roomCreated: created), isNull);
    });

    test('is not judged without the create event', () {
      expect(classify(const Duration(days: 1)), isNull);
    });
  });

  group('a bridge ghost sending something much older than now', () {
    test('is backfill after five minutes', () {
      expect(
        classify(const Duration(minutes: 6), fromBridge: true),
        BackfillReason.old,
      );
      expect(classify(const Duration(minutes: 4), fromBridge: true), isNull);
    });

    test('is news when it is a person, who may be on a slow connection', () {
      expect(classify(const Duration(minutes: 30)), isNull);
    });

    test('is news just now', () {
      expect(classify(const Duration(seconds: 1), fromBridge: true), isNull);
    });
  });

  group('the extra signals for ghosts', () {
    test('an event behind the newest one notified is history', () {
      expect(classify(const Duration(seconds: 1), fromBridge: true), isNull);
      expect(
        classify(const Duration(minutes: 3), fromBridge: true),
        BackfillReason.outOfOrder,
      );
    });

    test('a little disorder is still news', () {
      expect(classify(Duration.zero, fromBridge: true), isNull);
      expect(classify(const Duration(seconds: 1), fromBridge: true), isNull);
    });

    test('another room has its own newest event', () {
      expect(classify(Duration.zero, fromBridge: true), isNull);
      expect(
        classify(const Duration(minutes: 3), roomId: '!other:x', fromBridge: true),
        isNull,
      );
    });

    test('a rush of events that are not fresh is a burst', () {
      final reasons = [
        for (var i = 0; i < 7; i++)
          detector.classify(
            roomId: room,
            fromBridge: true,
            // Four minutes old: not old enough alone, and each a little
            // newer than the last, so not out of order either.
            eventTime: now.subtract(Duration(minutes: 4, seconds: 10 - i)),
            now: now.add(Duration(milliseconds: 300 * i)),
          ),
      ];
      expect(reasons.take(4), everyElement(isNull));
      expect(reasons.skip(4), everyElement(BackfillReason.burst));
    });

    test('a person sending five messages quickly is news', () {
      final reasons = [
        for (var i = 0; i < 8; i++)
          detector.classify(
            roomId: room,
            eventTime: now.add(Duration(milliseconds: 300 * i)),
            now: now.add(Duration(milliseconds: 300 * i + 50)),
          ),
      ];
      expect(reasons, everyElement(isNull));
    });

    test('and so is a ghost relaying fresh messages in a rush', () {
      final reasons = [
        for (var i = 0; i < 8; i++)
          detector.classify(
            roomId: room,
            fromBridge: true,
            eventTime: now.add(Duration(milliseconds: 300 * i)),
            now: now.add(Duration(milliseconds: 300 * i + 50)),
          ),
      ];
      expect(reasons, everyElement(isNull));
    });
  });

  group('the silent notification of a burst', () {
    test('is the first only', () {
      expect(detector.firstBackfill(room), isTrue);
      expect(detector.firstBackfill(room), isFalse);
      expect(detector.firstBackfill(room), isFalse);
    });

    test('comes again for a burst after news', () {
      expect(detector.firstBackfill(room), isTrue);
      detector.noteNews(room);
      expect(detector.firstBackfill(room), isTrue);
    });

    test('is per room', () {
      expect(detector.firstBackfill(room), isTrue);
      expect(detector.firstBackfill('!other:x'), isTrue);
    });
  });

  group('the room creation time', () {
    test('is read from the create event in the room state', () async {
      final client = await createSearchTestClient();
      final r = Room(id: '!fresh:example.org', client: client);
      expect(roomCreationTime(r), isNull);
      r.setState(
        Event(
          type: EventTypes.RoomCreate,
          stateKey: '',
          content: {'creator': '@a:b'},
          eventId: r'$create',
          senderId: '@a:b',
          originServerTs: DateTime(2025, 11, 21),
          room: r,
        ),
      );
      expect(roomCreationTime(r), DateTime(2025, 11, 21));
    });
  });
}
