// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:fluffychat/utils/haptics.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:matrix/matrix.dart';

import 'message_search/search_test_client.dart';

const _me = '@test:fakeServer.notExisting';
const _friend = '@friend:fakeServer.notExisting';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final now = DateTime(2026, 11, 29, 12);
  late Client client;
  late Room room;
  late List<String> played;
  late DateTime clock;
  var enabled = true;
  var supported = true;

  Haptics haptics() => Haptics(
    now: () => clock,
    enabled: () => enabled,
    supported: () => supported,
  );

  Event event(
    String id, {
    String sender = _friend,
    String type = EventTypes.Message,
    Map<String, Object?>? content,
    DateTime? at,
    EventStatus status = EventStatus.synced,
  }) => Event(
    eventId: id,
    type: type,
    content: content ?? {'msgtype': 'm.text', 'body': 'hi'},
    senderId: sender,
    originServerTs: at ?? now,
    room: room,
    status: status,
  );

  Event reaction(String id, String target, {String sender = _friend}) => event(
    id,
    sender: sender,
    type: EventTypes.Reaction,
    content: {
      'm.relates_to': {
        'rel_type': RelationshipTypes.reaction,
        'event_id': target,
        'key': '👍',
      },
    },
  );

  setUp(() async {
    client = await createSearchTestClient();
    room = Room(id: '!room:fakeServer.notExisting', client: client);
    played = [];
    clock = now;
    enabled = true;
    supported = true;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, (call) async {
          if (call.method == 'HapticFeedback.vibrate') {
            played.add(call.arguments as String? ?? 'vibrate');
          }
          return null;
        });
  });

  tearDown(() async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, null);
    await client.dispose(closeDatabase: true);
  });

  test('the test client is signed in as the user the tests expect', () {
    expect(client.userID, _me);
  });

  group('what each event feels like', () {
    test('a send is a light impact', () async {
      haptics().messageSent();
      expect(played, ['HapticFeedbackType.lightImpact']);
    });

    test('a received message is a selection click', () {
      haptics().messageReceivedInOpenChat();
      expect(played, ['HapticFeedbackType.selectionClick']);
    });

    test('a reaction you choose is a medium impact', () {
      haptics().reactionChosen();
      expect(played, ['HapticFeedbackType.mediumImpact']);
    });

    test('a reaction you receive is a selection click', () {
      haptics().reactionReceived();
      expect(played, ['HapticFeedbackType.selectionClick']);
    });

    test('opening the message menu is a heavy impact', () {
      haptics().messageMenuOpened();
      expect(played, ['HapticFeedbackType.heavyImpact']);
    });

    test('crossing a swipe threshold is a light impact', () {
      haptics().thresholdCrossed();
      expect(played, ['HapticFeedbackType.lightImpact']);
    });
  });

  group('when nothing is felt', () {
    test('with the setting off', () {
      enabled = false;
      haptics()
        ..messageSent()
        ..messageReceivedInOpenChat()
        ..reactionChosen()
        ..reactionReceived()
        ..messageMenuOpened()
        ..thresholdCrossed();
      expect(played, isEmpty);
    });

    test('on desktop and web', () {
      supported = false;
      haptics()
        ..messageSent()
        ..messageReceivedInOpenChat()
        ..reactionChosen();
      expect(played, isEmpty);
    });
  });

  // The vibration that builds under a firm press: Android plays it from a
  // waveform (PeekRamp.kt), iOS from a Core Haptics pattern
  // (ios/Runner/EffectHaptics.swift), both on the effect haptics channel.
  group('the firm press ramp', () {
    /// Each call as its method and, when it has some, its arguments.
    late List<String> sent;

    setUp(() {
      sent = [];
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(
            const MethodChannel('chat.fluffy.fluffychat/haptics'),
            (call) async {
              sent.add(
                call.arguments == null
                    ? call.method
                    : '${call.method} ${call.arguments}',
              );
              return true;
            },
          );
    });

    tearDown(() {
      debugDefaultTargetPlatformOverride = null;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(
            const MethodChannel('chat.fluffy.fluffychat/haptics'),
            null,
          );
    });

    for (final (platform, plays) in [
      (TargetPlatform.android, true),
      (TargetPlatform.iOS, true),
      (TargetPlatform.macOS, false),
      (TargetPlatform.windows, false),
    ]) {
      test('${plays ? 'plays' : 'plays nothing'} on ${platform.name}', () {
        debugDefaultTargetPlatformOverride = platform;
        haptics()
          ..chatPeekRamp(0.25, const Duration(milliseconds: 600))
          ..chatPeekRampStop();
        expect(
          sent,
          plays
              ? ['peekRamp {from: 0.25, durationMs: 600}', 'peekRampStop']
              : isEmpty,
        );
      });
    }
  });

  group('the throttle on incoming events', () {
    test('a burst is felt once', () {
      final h = haptics();
      for (var i = 0; i < 5; i++) {
        h.messageReceivedInOpenChat();
        clock = clock.add(const Duration(milliseconds: 100));
      }
      expect(played, hasLength(1));
    });

    test('the next one after the interval is felt', () {
      final h = haptics()..messageReceivedInOpenChat();
      clock = clock.add(Haptics.incomingInterval);
      h.messageReceivedInOpenChat();
      expect(played, hasLength(2));
    });

    test('messages and reactions share one throttle', () {
      haptics()
        ..messageReceivedInOpenChat()
        ..reactionReceived();
      expect(played, hasLength(1));
    });

    test('a setting-off call does not use up the interval', () {
      enabled = false;
      final h = haptics()..messageReceivedInOpenChat();
      enabled = true;
      h.messageReceivedInOpenChat();
      expect(played, hasLength(1));
    });

    test('sends are never throttled', () {
      haptics()
        ..messageSent()
        ..messageSent();
      expect(played, hasLength(2));
    });
  });

  group('which events earn a cue', () {
    IncomingCue? cue(
      Event e, {
      bool live = true,
      Event? Function(String)? lookup,
    }) => Haptics.incomingCue(e, timelineLive: live, now: now, lookup: lookup);

    test('a message from someone else', () {
      expect(cue(event(r'$a')), IncomingCue.message);
    });

    test('a sticker from someone else', () {
      expect(cue(event(r'$a', type: EventTypes.Sticker)), IncomingCue.message);
    });

    test('not the echo of your own message', () {
      expect(cue(event(r'$a', sender: _me)), isNull);
    });

    test('not an edit', () {
      final edit = event(
        r'$e',
        content: {
          'msgtype': 'm.text',
          'body': '* fixed',
          'm.new_content': {'msgtype': 'm.text', 'body': 'fixed'},
          'm.relates_to': {
            'rel_type': RelationshipTypes.edit,
            'event_id': r'$a',
          },
        },
      );
      expect(cue(edit), isNull);
    });

    test('not a redacted message', () {
      final gone = event(r'$a')
        ..setRedactionEvent(event(r'$r', type: EventTypes.Redaction));
      expect(cue(gone), isNull);
    });

    test('not a redaction, a state event or a read marker', () {
      expect(cue(event(r'$r', type: EventTypes.Redaction)), isNull);
      expect(cue(event(r'$s', type: EventTypes.RoomName)), isNull);
      expect(cue(event(r'$m', type: 'm.fully_read')), isNull);
      expect(cue(event(r'$t', type: 'm.typing')), isNull);
    });

    test('not a message still being sent', () {
      expect(cue(event(r'$a', status: EventStatus.sending)), isNull);
    });

    test('not backfill: an event older than the freshness window', () {
      final old = event(
        r'$a',
        at: now.subtract(Haptics.freshness + const Duration(seconds: 1)),
      );
      expect(cue(old), isNull);
    });

    test('not while the timeline is still opening', () {
      expect(cue(event(r'$a'), live: false), isNull);
    });

    test('a reaction to your own message', () {
      final mine = event(r'$mine', sender: _me);
      expect(
        cue(reaction(r'$x', r'$mine'), lookup: (id) => mine),
        IncomingCue.reaction,
      );
    });

    test('not a reaction to someone else\'s message', () {
      final theirs = event(r'$theirs', sender: '@other:fakeServer.notExisting');
      expect(cue(reaction(r'$x', r'$theirs'), lookup: (id) => theirs), isNull);
    });

    test('not a reaction to a message that is not loaded', () {
      expect(cue(reaction(r'$x', r'$gone'), lookup: (id) => null), isNull);
    });

    test('not your own reaction', () {
      final mine = event(r'$mine', sender: _me);
      expect(
        cue(reaction(r'$x', r'$mine', sender: _me), lookup: (id) => mine),
        isNull,
      );
    });
  });
}
