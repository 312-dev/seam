// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:fluffychat/utils/feedback_cues.dart';
import 'package:fluffychat/utils/haptics.dart';
import 'package:fluffychat/utils/ui_sounds.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:matrix/matrix.dart';

import 'message_search/search_test_client.dart';

const _me = '@test:fakeServer.notExisting';
const _friend = '@friend:fakeServer.notExisting';

class _FakePlayer implements SoundPlayer {
  final played = <UiSound>[];

  @override
  Future<void> load(UiSound sound) async {}

  @override
  void play(UiSound sound) => played.add(sound);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final now = DateTime(2026, 11, 29, 12);
  late Client client;
  late Room room;
  late List<String> felt;
  late _FakePlayer player;
  late DateTime clock;
  var hapticsOn = true;
  var soundsOn = true;

  FeedbackCues cues() => FeedbackCues(
    haptics: Haptics(
      now: () => clock,
      enabled: () => hapticsOn,
      supported: () => true,
    ),
    sounds: UiSounds(
      player: player,
      now: () => clock,
      enabled: () => soundsOn,
      supported: () => true,
      foreground: () => true,
    ),
    now: () => clock,
  );

  Event event(
    String id, {
    String sender = _friend,
    String type = EventTypes.Message,
    Map<String, Object?>? content,
    DateTime? at,
  }) => Event(
    eventId: id,
    type: type,
    content: content ?? {'msgtype': 'm.text', 'body': 'hi'},
    senderId: sender,
    originServerTs: at ?? now,
    room: room,
    status: EventStatus.synced,
  );

  Event reaction(String id, String target, String key) => event(
    id,
    type: EventTypes.Reaction,
    content: {
      'm.relates_to': {
        'rel_type': RelationshipTypes.reaction,
        'event_id': target,
        'key': key,
      },
    },
  );

  setUp(() async {
    client = await createSearchTestClient();
    room = Room(id: '!room:fakeServer.notExisting', client: client);
    felt = [];
    player = _FakePlayer();
    clock = now;
    hapticsOn = true;
    soundsOn = true;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, (call) async {
          if (call.method == 'HapticFeedback.vibrate') {
            felt.add(call.arguments as String? ?? 'vibrate');
          }
          return null;
        });
  });

  tearDown(() async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, null);
    await client.dispose(closeDatabase: true);
  });

  test('a send is felt and heard', () {
    cues().messageSent();
    expect(felt, ['HapticFeedbackType.lightImpact']);
    expect(player.played, [UiSound.messageSent]);
  });

  test('a message from someone else is felt and heard', () {
    cues().eventArrived(event(r'$a'), timelineLive: true);
    expect(felt, ['HapticFeedbackType.selectionClick']);
    expect(player.played, [UiSound.messageReceived]);
  });

  test('the echo of your own message, an edit, history and the opening '
      'timeline are neither', () {
    final c = cues();
    c.eventArrived(event(r'$a', sender: _me), timelineLive: true);
    c.eventArrived(
      event(
        r'$e',
        content: {
          'msgtype': 'm.text',
          'body': '* x',
          'm.new_content': {'msgtype': 'm.text', 'body': 'x'},
          'm.relates_to': {
            'rel_type': RelationshipTypes.edit,
            'event_id': r'$a',
          },
        },
      ),
      timelineLive: true,
    );
    c.eventArrived(
      event(
        r'$old',
        at: now.subtract(Haptics.freshness + const Duration(seconds: 1)),
      ),
      timelineLive: true,
    );
    c.eventArrived(event(r'$b'), timelineLive: false);
    expect(felt, isEmpty);
    expect(player.played, isEmpty);
  });

  test('a reaction to your message plays the sound of its type', () {
    final mine = event(r'$mine', sender: _me);
    cues().eventArrived(
      reaction(r'$x', r'$mine', '😂'),
      timelineLive: true,
      lookup: (id) => mine,
    );
    expect(felt, ['HapticFeedbackType.selectionClick']);
    expect(player.played, [UiSound.reactionHaha]);
  });

  test('a reaction to a message of someone else is neither', () {
    final theirs = event(r'$theirs');
    cues().eventArrived(
      reaction(r'$x', r'$theirs', '👍'),
      timelineLive: true,
      lookup: (id) => theirs,
    );
    expect(felt, isEmpty);
    expect(player.played, isEmpty);
  });

  test('a reaction without a key is the generic sound', () {
    final mine = event(r'$mine', sender: _me);
    final bare = event(
      r'$x',
      type: EventTypes.Reaction,
      content: {
        'm.relates_to': {
          'rel_type': RelationshipTypes.reaction,
          'event_id': r'$mine',
        },
      },
    );
    cues().eventArrived(bare, timelineLive: true, lookup: (id) => mine);
    expect(player.played, [UiSound.reactionGeneric]);
  });

  test('a reaction you choose is felt and heard by its type', () {
    cues().reactionChosen('👎🏽');
    expect(felt, ['HapticFeedbackType.mediumImpact']);
    expect(player.played, [UiSound.reactionThumbsDown]);
  });

  test('one throttle serves both: a burst is felt once and heard once', () {
    final c = cues();
    for (var i = 0; i < 4; i++) {
      c.eventArrived(event('\$m$i'), timelineLive: true);
      clock = clock.add(const Duration(milliseconds: 100));
    }
    expect(felt, hasLength(1));
    expect(player.played, hasLength(1));
  });

  test('sounds off leaves the haptics on, and the other way round', () {
    soundsOn = false;
    cues()
      ..messageSent()
      ..eventArrived(event(r'$a'), timelineLive: true);
    expect(felt, hasLength(2));
    expect(player.played, isEmpty);

    felt.clear();
    soundsOn = true;
    hapticsOn = false;
    clock = clock.add(const Duration(minutes: 1));
    cues()
      ..messageSent()
      ..eventArrived(event(r'$b', at: clock), timelineLive: true);
    expect(felt, isEmpty);
    expect(player.played, [UiSound.messageSent, UiSound.messageReceived]);
  });
}
