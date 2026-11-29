// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:fluffychat/utils/haptics.dart';
import 'package:fluffychat/utils/ui_sounds.dart';
import 'package:flutter_test/flutter_test.dart';

class _FakePlayer implements SoundPlayer {
  final loaded = <UiSound>[];
  final played = <UiSound>[];

  @override
  Future<void> load(UiSound sound) async => loaded.add(sound);

  @override
  void play(UiSound sound) => played.add(sound);
}

void main() {
  group('which sound a reaction gets', () {
    UiSound of(String key) => reactionSoundFor(key);

    test('the six standard tapbacks each have their own', () {
      expect(of('❤️'), UiSound.reactionHeart);
      expect(of('👍'), UiSound.reactionThumbsUp);
      expect(of('👎'), UiSound.reactionThumbsDown);
      expect(of('😂'), UiSound.reactionHaha);
      expect(of('‼️'), UiSound.reactionEmphasis);
      expect(of('❓'), UiSound.reactionQuestion);
    });

    test('hearts, with or without the emoji variation selector', () {
      for (final key in ['❤️', '❤', '♥️', '♥']) {
        expect(of(key), UiSound.reactionHeart, reason: key);
      }
    });

    test('laughing faces', () {
      for (final key in ['😂', '🤣']) {
        expect(of(key), UiSound.reactionHaha, reason: key);
      }
    });

    test('exclamation marks', () {
      for (final key in ['‼️', '‼', '❗', '❗️', '❕', '!!', '!']) {
        expect(of(key), UiSound.reactionEmphasis, reason: key);
      }
    });

    test('question marks', () {
      for (final key in ['❓', '❔', '?', '？']) {
        expect(of(key), UiSound.reactionQuestion, reason: key);
      }
    });

    test('thumbs in every skin tone', () {
      for (final tone in ['', '🏻', '🏼', '🏽', '🏾', '🏿']) {
        expect(of('👍$tone'), UiSound.reactionThumbsUp, reason: 'up $tone');
        expect(of('👎$tone'), UiSound.reactionThumbsDown, reason: 'down $tone');
      }
    });

    test('a key padded with spaces', () {
      expect(of(' 👍 '), UiSound.reactionThumbsUp);
    });

    test('every other reaction is the generic one', () {
      for (final key in [
        '🎉',
        '🔥',
        '😢',
        '🙏',
        '👏',
        '💯',
        '👍👍',
        'lol',
        '',
      ]) {
        expect(of(key), UiSound.reactionGeneric, reason: key);
      }
    });
  });

  group('the sounds of the app', () {
    late _FakePlayer player;
    late DateTime clock;
    var enabled = true;
    var supported = true;
    var foreground = true;

    UiSounds sounds() => UiSounds(
      player: player,
      now: () => clock,
      enabled: () => enabled,
      supported: () => supported,
      foreground: () => foreground,
    );

    setUp(() {
      player = _FakePlayer();
      clock = DateTime(2026, 11, 29, 12);
      enabled = true;
      supported = true;
      foreground = true;
    });

    test('a send plays the sent sound, and sends are not throttled', () {
      sounds()
        ..messageSent()
        ..messageSent();
      expect(player.played, [UiSound.messageSent, UiSound.messageSent]);
    });

    test('a received message plays the received sound', () {
      sounds().messageReceivedInOpenChat();
      expect(player.played, [UiSound.messageReceived]);
    });

    test('a reaction you receive or choose plays the sound of its type', () {
      sounds()
        ..reactionReceived('😂')
        ..reactionChosen('🔥');
      expect(player.played, [UiSound.reactionHaha, UiSound.reactionGeneric]);
    });

    test('with the setting off nothing plays', () {
      enabled = false;
      sounds()
        ..messageSent()
        ..messageReceivedInOpenChat()
        ..reactionReceived('👍')
        ..reactionChosen('👍');
      expect(player.played, isEmpty);
    });

    test('off the phone nothing plays', () {
      supported = false;
      sounds()
        ..messageSent()
        ..messageReceivedInOpenChat();
      expect(player.played, isEmpty);
    });

    test('with the app in the background nothing plays', () {
      foreground = false;
      sounds()
        ..messageSent()
        ..reactionChosen('👍');
      expect(player.played, isEmpty);
    });

    test('incoming events share the throttle of the haptics', () {
      final s = sounds();
      for (var i = 0; i < 5; i++) {
        s.messageReceivedInOpenChat();
        clock = clock.add(const Duration(milliseconds: 100));
      }
      expect(player.played, hasLength(1));
      clock = clock.add(Haptics.incomingInterval);
      s.reactionReceived('❤️');
      expect(player.played, hasLength(2));
    });

    test('a call with the setting off does not use up the interval', () {
      enabled = false;
      final s = sounds()..messageReceivedInOpenChat();
      enabled = true;
      s.messageReceivedInOpenChat();
      expect(player.played, hasLength(1));
    });

    test('the clips are loaded once, however often warmUp is called', () async {
      final s = sounds();
      await s.warmUp();
      await s.warmUp();
      expect(player.loaded.toSet(), UiSound.values.toSet());
      expect(player.loaded, hasLength(UiSound.values.length));
    });

    test('nothing is loaded where nothing plays', () async {
      supported = false;
      await sounds().warmUp();
      expect(player.loaded, isEmpty);
    });
  });
}
