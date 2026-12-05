// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

// ignore_for_file: implementation_imports, depend_on_referenced_packages

import 'package:fluffychat/config/setting_keys.dart';
import 'package:fluffychat/pages/chat/events/timeline_entry.dart';
import 'package:fluffychat/utils/failed_send.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:matrix/matrix.dart';
import 'package:matrix/src/models/timeline_chunk.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'message_search/search_test_client.dart';

/// A bridged room that records what is sent through it instead of sending.
class _BridgedRoom extends Room {
  final sent = <(String, Map<String, dynamic>)>[];

  _BridgedRoom(String id, Client client) : super(id: id, client: client);

  @override
  Future<Event?> getEventById(String eventId) async => null;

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
    sent.add((type, content));
    return '\$resent';
  }
}

const _bot = '@imessagebot:example.org';
const _alice = '@alice:example.org';

/// The text a mautrix bridgev2 bridge sends as its error notice, as it
/// arrived in Grayson's iMessage chat (see `ToNoticeEvent` in
/// mautrix-go's `bridgev2/messagestatus.go`).
const _reason = "You're not logged in (receiver login is not logged in)";
const _noticeBody = '⚠️ Your message was not bridged: $_reason';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Client client;
  late _BridgedRoom room;
  var ts = 0;

  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    await AppSettings.init(loadWebConfigFile: false);
    client = await createSearchTestClient();
    room = _BridgedRoom('!imessage:example.org', client);
    room.setState(
      StrippedStateEvent(
        type: 'm.bridge',
        content: {
          'bridgebot': _bot,
          'protocol': {'id': 'imessage', 'displayname': 'iMessage'},
        },
        senderId: _bot,
        stateKey: 'imessage',
      ),
    );
  });

  Event event(
    String id,
    String type,
    Map<String, Object?> content, {
    required String sender,
  }) => Event(
    content: content,
    type: type,
    eventId: id,
    senderId: sender,
    originServerTs: DateTime(2026, 12, 5, 11, 50).add(Duration(seconds: ts++)),
    status: EventStatus.synced,
    room: room,
  );

  Event mine(String id, String body) => event(id, EventTypes.Message, {
    'msgtype': MessageTypes.Text,
    'body': body,
  }, sender: client.userID!);

  Event status(
    String id,
    String target,
    String status, {
    String? message,
    String sender = _bot,
  }) => event(id, 'com.beeper.message_send_status', {
    'm.relates_to': {'rel_type': 'm.reference', 'event_id': target},
    'status': status,
    'reason': 'm.event_not_handled',
    'message': ?message,
    'internal_error': 'internal detail, never shown',
  }, sender: sender);

  Event notice(
    String id,
    String target, {
    String body = _noticeBody,
    String sender = _bot,
  }) => event(id, EventTypes.Message, {
    'msgtype': MessageTypes.Notice,
    'body': body,
    'm.relates_to': {
      'm.in_reply_to': {'event_id': target},
    },
    'm.mentions': {
      'user_ids': [client.userID],
    },
  }, sender: sender);

  /// The entries of a timeline of [oldestFirst], as the chat lists them.
  TimelineEntries entriesOf(List<Event> oldestFirst) => TimelineEntries.of(
    Timeline(
      room: room,
      chunk: TimelineChunk(events: oldestFirst.reversed.toList()),
    ),
  );

  List<String> ids(TimelineEntries entries) => [
    for (final event in entries.events) event.eventId,
  ];

  group('a com.beeper.message_send_status event', () {
    test('FAIL_RETRIABLE marks the message failed with its message', () {
      final message = mine('\$m1', 'Hey');
      final entries = entriesOf([
        message,
        status('\$s1', '\$m1', 'FAIL_RETRIABLE', message: _reason),
      ]);
      expect(entries.bridgeFailures.of(message)?.reason, _reason);
      // The status event itself is never drawn.
      expect(ids(entries), ['\$m1']);
    });

    test('FAIL_PERMANENT without a message marks it failed with no '
        'reason, never the internal error', () {
      final message = mine('\$m1', 'Hey');
      final entries = entriesOf([
        message,
        status('\$s1', '\$m1', 'FAIL_PERMANENT'),
      ]);
      expect(entries.bridgeFailures.of(message), isNotNull);
      expect(entries.bridgeFailures.of(message)!.reason, isNull);
    });

    test('SUCCESS after a failure clears it', () {
      final message = mine('\$m1', 'Hey');
      final entries = entriesOf([
        message,
        status('\$s1', '\$m1', 'FAIL_RETRIABLE', message: _reason),
        status('\$s2', '\$m1', 'SUCCESS'),
      ]);
      expect(entries.bridgeFailures.of(message), isNull);
    });

    test('PENDING marks nothing', () {
      final message = mine('\$m1', 'Hey');
      final entries = entriesOf([message, status('\$s1', '\$m1', 'PENDING')]);
      expect(entries.bridgeFailures.of(message), isNull);
    });

    test('from a member who is not the bridge bot marks nothing', () {
      final message = mine('\$m1', 'Hey');
      final entries = entriesOf([
        message,
        status('\$s1', '\$m1', 'FAIL_PERMANENT', sender: _alice),
      ]);
      expect(entries.bridgeFailures.of(message), isNull);
    });

    test('decides over the notice, which is hidden', () {
      final message = mine('\$m1', 'Hey');
      final entries = entriesOf([
        message,
        status('\$s1', '\$m1', 'FAIL_RETRIABLE', message: 'From the status'),
        notice('\$n1', '\$m1'),
      ]);
      expect(entries.bridgeFailures.of(message)?.reason, 'From the status');
      expect(ids(entries), ['\$m1']);
    });
  });

  group("the bridge bot's error notice", () {
    test('marks the message it answers failed and is hidden', () {
      final message = mine('\$m1', 'Hey');
      final second = mine('\$m2', 'You there?');
      final entries = entriesOf([
        message,
        second,
        notice('\$n1', '\$m1'),
        notice('\$n2', '\$m2'),
      ]);
      expect(entries.bridgeFailures.of(message)?.reason, _reason);
      expect(entries.bridgeFailures.of(second)?.reason, _reason);
      expect(ids(entries), ['\$m2', '\$m1']);
    });

    test('"may not have been bridged" marks it failed too', () {
      final message = mine('\$m1', 'Hey');
      final entries = entriesOf([
        message,
        notice(
          '\$n1',
          '\$m1',
          body:
              '⚠️ Your message may not have been bridged: '
              'timed out',
        ),
      ]);
      expect(entries.bridgeFailures.of(message)?.reason, 'timed out');
    });

    test('a look-alike notice from someone else marks nothing and stays', () {
      final message = mine('\$m1', 'Hey');
      final entries = entriesOf([
        message,
        notice('\$n1', '\$m1', sender: _alice),
      ]);
      expect(entries.bridgeFailures.of(message), isNull);
      expect(ids(entries), ['\$n1', '\$m1']);
    });

    test('a bot notice with other text marks nothing and stays', () {
      final message = mine('\$m1', 'Hey');
      final entries = entriesOf([
        message,
        notice('\$n1', '\$m1', body: 'Your message was not bridged: quoted'),
      ]);
      expect(entries.bridgeFailures.of(message), isNull);
      expect(ids(entries), ['\$n1', '\$m1']);
    });

    test("a notice answering someone else's message marks nothing", () {
      final theirs = event('\$t1', EventTypes.Message, {
        'msgtype': MessageTypes.Text,
        'body': 'Hi',
      }, sender: _alice);
      final entries = entriesOf([theirs, notice('\$n1', '\$t1')]);
      expect(entries.bridgeFailures.of(theirs), isNull);
      expect(ids(entries), ['\$n1', '\$t1']);
    });

    test('is overruled by a later SUCCESS status, and then stays', () {
      final message = mine('\$m1', 'Hey');
      final entries = entriesOf([
        message,
        notice('\$n1', '\$m1'),
        status('\$s1', '\$m1', 'SUCCESS'),
      ]);
      expect(entries.bridgeFailures.of(message), isNull);
      expect(ids(entries), ['\$n1', '\$m1']);
    });
  });

  test('Send again sends the content as a new message', () async {
    final message = event('\$m1', EventTypes.Message, {
      'msgtype': MessageTypes.Text,
      'body': 'Hey',
      'format': 'org.matrix.custom.html',
      'formatted_body': '<b>Hey</b>',
    }, sender: client.userID!);
    room.sent.clear();
    await FailedSend.sendAgain(message);
    expect(room.sent, hasLength(1));
    final (type, content) = room.sent.single;
    expect(type, EventTypes.Message);
    expect(content['body'], 'Hey');
    expect(content['formatted_body'], '<b>Hey</b>');
    // The failed message itself is left as it is.
    expect(message.status, EventStatus.synced);
  });
}
