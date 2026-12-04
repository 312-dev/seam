// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';

import 'package:fluffychat/utils/failed_send.dart';
import 'package:fluffychat/utils/merged_contacts/merged_timeline.dart';
import 'package:fluffychat/utils/prepare_media.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:matrix/matrix.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

/// A room whose texts fail while their body is in [failing], shown as the
/// SDK shows a send: sending, then sent or failed.
class _RetryRoom extends Room {
  _RetryRoom(Client client, String id) : super(id: id, client: client);

  final failing = <String>{};

  /// While set, each send waits for it before it starts.
  Completer<void>? gate;

  /// The texts that reached the server, in order.
  final log = <String>[];

  @override
  Future<String?> sendEvent(
    Map<String, dynamic> content, {
    String type = EventTypes.Message,
    String? txid,
    Event? inReplyTo,
    String? editEventId,
    String? threadRootEventId,
    String? threadLastEventId,
    bool displayPendingEvent = true,
  }) async {
    final body = content['body'] as String;
    await gate?.future;
    await setSendStatus(this, txid!, EventStatus.sending);
    if (failing.contains(body)) {
      await setSendStatus(this, txid, EventStatus.error);
      return null;
    }
    log.add(body);
    return '\$$body';
  }
}

/// A failed message tried again leaves its place at once and shows as
/// sending at the newest end of the timeline; failing again, it stays
/// there. Several go there in the order they were tried.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Client client;

  setUpAll(() async {
    client = Client(
      'Retry Moves Down Test',
      httpClient: FakeMatrixApi(),
      database: await MatrixSdkDatabase.init(
        'Retry Moves Down Test',
        database: await databaseFactoryFfi.openDatabase(
          inMemoryDatabasePath,
          options: OpenDatabaseOptions(singleInstance: false),
        ),
        sqfliteFactory: databaseFactoryFfi,
      ),
    );
    await client.init(
      newHomeserver: Uri.parse('https://fakeserver.notexisting'),
      newDeviceID: 'ABCD1234',
      newDeviceName: 'Retry Moves Down Test',
      newToken: '1234',
      newUserID: '@test:fakeServer.notExisting',
    );
    client.backgroundSync = false;
  });

  Future<void> settle() async {
    for (var i = 0; i < 20; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }
  }

  var round = 0;

  /// A room standing for one the client has, with a timeline open, the
  /// failed texts [failed] in it, oldest first, then a newer message from
  /// someone else.
  Future<(_RetryRoom, Timeline)> open(List<String> failed) async {
    round++;
    final room = _RetryRoom(
      client,
      client.rooms.firstWhere((room) => !room.isSpace).id,
    );
    final timeline = await room.getTimeline();
    for (final body in failed) {
      final txid = 'txn-$round-$body';
      await showQueuedMessage(room, txid, {
        'msgtype': MessageTypes.Text,
        'body': body,
      });
      await setSendStatus(room, txid, EventStatus.error);
    }
    await client.handleSync(
      SyncUpdate(
        nextBatch: '',
        rooms: RoomsUpdate(
          join: {
            room.id: JoinedRoomUpdate(
              timeline: TimelineUpdate(
                events: [
                  MatrixEvent(
                    content: {'msgtype': MessageTypes.Text, 'body': 'later'},
                    type: EventTypes.Message,
                    eventId: '\$later-$round',
                    senderId: '@alice:fakeServer.notExisting',
                    originServerTs: DateTime.now(),
                  ),
                ],
              ),
            ),
          },
        ),
      ),
    );
    await settle();
    return (room, timeline);
  }

  String txid(String body) => 'txn-$round-$body';

  Event shown(Timeline timeline, String body) =>
      timeline.events.singleWhere((e) => e.transactionId == txid(body));

  /// The failed message as the app holds it to try again, in [room]: the
  /// timeline's copies belong to the client's own room object.
  Future<Event> failed(Room room, String body) async =>
      (await client.database.getEventById(txid(body), room))!;

  int indexOf(Timeline timeline, String body) =>
      timeline.events.indexWhere((e) => e.transactionId == txid(body));

  test('a retry moves to the newest end at the tap, as sending, and leaves '
      'its old place', () async {
    final (room, timeline) = await open(['one', 'two', 'three']);
    room
      ..failing.add('two')
      ..gate = Completer<void>();
    expect(indexOf(timeline, 'two'), isNot(0));
    final tapped = DateTime.now();
    FailedSend.retry(await failed(room, 'two'), timeline);
    // The send has not started.
    await settle();
    expect(indexOf(timeline, 'two'), 0);
    expect(shown(timeline, 'two').status, EventStatus.sending);
    expect(
      timeline.events.where((e) => e.transactionId == txid('two')),
      hasLength(1),
      reason: 'its old place is empty',
    );
    // Stored with the time of the retry, which a merged contact's timeline
    // sorts by.
    final stored = await client.database.getEventById(txid('two'), room);
    expect(stored!.originServerTs.isBefore(tapped), isFalse);
    room.gate!.complete();
    await settle();
  });

  test('failing again, a retried message stays at the newest end', () async {
    final (room, timeline) = await open(['one', 'two', 'three']);
    room.failing.add('one');
    FailedSend.retry(await failed(room, 'one'), timeline);
    await settle();
    expect(room.log, isEmpty);
    expect(shown(timeline, 'one').status, EventStatus.error);
    expect(indexOf(timeline, 'one'), 0);
  });

  /// The chat closed and opened again: a new timeline of the room, from
  /// what is stored on this device.
  Future<Timeline> reopen(Room room, Timeline timeline) async {
    timeline.cancelSubscriptions();
    return room.getTimeline();
  }

  test('reopened while it is sent, a retried message is still at the '
      'newest end', () async {
    final (room, timeline) = await open(['one', 'two', 'three']);
    room.gate = Completer<void>();
    FailedSend.retry(await failed(room, 'one'), timeline);
    await settle();
    final again = await reopen(room, timeline);
    expect(indexOf(again, 'one'), 0);
    expect(shown(again, 'one').status, EventStatus.sending);
    room.gate!.complete();
    await settle();
    again.cancelSubscriptions();
  });

  test('reopened after it failed again, a retried message is still at the '
      'newest end', () async {
    final (room, timeline) = await open(['one', 'two', 'three']);
    room.failing.add('one');
    FailedSend.retry(await failed(room, 'one'), timeline);
    await settle();
    final again = await reopen(room, timeline);
    expect(indexOf(again, 'one'), 0);
    expect(shown(again, 'one').status, EventStatus.error);
    again.cancelSubscriptions();
  });

  group('a merged contact', () {
    /// The merged timeline of the room [open] made and a second room.
    Future<MergedTimeline> merge(_RetryRoom room, Timeline own) async {
      own.cancelSubscriptions();
      final other = client.rooms.firstWhere(
        (r) => !r.isSpace && r.id != room.id,
      );
      return MergedTimeline.open([room, other]);
    }

    test('a retry sits at the newest end, once, from the tap', () async {
      final (room, own) = await open(['one', 'two', 'three']);
      final merged = await merge(room, own);
      room
        ..failing.add('two')
        ..gate = Completer<void>();
      expect(indexOf(merged, 'two'), isNot(0));
      FailedSend.retry(await failed(room, 'two'), merged);
      await settle();
      expect(indexOf(merged, 'two'), 0);
      expect(shown(merged, 'two').status, EventStatus.sending);
      room.gate!.complete();
      await settle();
      // Failed again: still there, once.
      expect(indexOf(merged, 'two'), 0);
      expect(shown(merged, 'two').status, EventStatus.error);
      merged.cancelSubscriptions();
    });

    test('several retries line up in the order tapped', () async {
      final (room, own) = await open(['one', 'two', 'three']);
      final merged = await merge(room, own);
      final three = await failed(room, 'three');
      final one = await failed(room, 'one');
      FailedSend.retry(three, merged);
      FailedSend.retry(one, merged);
      await settle();
      expect(room.log, ['three', 'one']);
      expect(indexOf(merged, 'one'), 0);
      expect(indexOf(merged, 'three'), 1);
      merged.cancelSubscriptions();
    });
  });

  test(
    'several retries line up at the newest end in the order tapped',
    () async {
      final (room, timeline) = await open(['one', 'two', 'three']);
      // Tapped: three, then one.
      final three = await failed(room, 'three');
      final one = await failed(room, 'one');
      FailedSend.retry(three, timeline);
      FailedSend.retry(one, timeline);
      await settle();
      expect(room.log, ['three', 'one']);
      // The newest end is index 0: the last one tried is newest.
      expect(indexOf(timeline, 'one'), 0);
      expect(indexOf(timeline, 'three'), 1);
    },
  );
}
