// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';

import 'package:audio_session/audio_session.dart';
import 'package:fluffychat/config/setting_keys.dart';
import 'package:fluffychat/utils/haptics.dart';
import 'package:fluffychat/utils/platform_infos.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:just_audio/just_audio.dart';
import 'package:matrix/matrix.dart';

/// The short clips the chat plays, each the file `assets/sounds/ui/<file>.wav`.
/// The sound of a new message notification is `new_message.wav` in the same
/// folder, played by the system and not listed here (see `docs/sounds.md`).
enum UiSound {
  /// The user's message was handed to the send queue.
  messageSent('message_sent'),

  /// A message from someone else arrived in the open chat. Quiet.
  messageReceived('message_received'),

  reactionHeart('reaction_heart'),
  reactionThumbsUp('reaction_thumbs_up'),
  reactionThumbsDown('reaction_thumbs_down'),
  reactionHaha('reaction_haha'),
  reactionEmphasis('reaction_emphasis'),
  reactionQuestion('reaction_question'),

  /// Any reaction that is not one of the six above.
  reactionGeneric('reaction_generic');

  const UiSound(this.file);

  final String file;

  /// The asset key to load the clip by.
  String get asset => 'assets/sounds/ui/$file.wav';
}

/// The emoji variation selectors and the skin tone modifiers.
final _selectorsAndTones = RegExp(
  r'[\u{FE0E}\u{FE0F}\u{1F3FB}-\u{1F3FF}]',
  unicode: true,
);

/// The sound of the reaction [key], the emoji (or text) of an `m.reaction`.
///
/// The six iMessage tapbacks each have their own sound and every other key
/// the generic one. The variants a client or a bridge may send for a tapback
/// count as it: the emoji with or without its variation selector, both
/// laughing faces, the exclamation and question marks as emoji or as plain
/// text, and the thumbs in any skin tone.
UiSound reactionSoundFor(String key) {
  final bare = key.replaceAll(_selectorsAndTones, '').trim();
  return switch (bare) {
    '❤' || '♥' => UiSound.reactionHeart,
    '👍' => UiSound.reactionThumbsUp,
    '👎' => UiSound.reactionThumbsDown,
    '😂' || '🤣' => UiSound.reactionHaha,
    '‼' || '❗' || '❕' || '!!' || '!' => UiSound.reactionEmphasis,
    '❓' || '❔' || '?' || '？' => UiSound.reactionQuestion,
    _ => UiSound.reactionGeneric,
  };
}

/// Where [UiSounds] plays its clips. Tests put a fake here.
abstract class SoundPlayer {
  /// Gets [sound] ready so that [play] starts at once.
  Future<void> load(UiSound sound);

  /// Plays [sound] from its start, over whatever else is playing, without
  /// waiting for it to end.
  void play(UiSound sound);
}

/// Plays the clips with `just_audio`, one player per clip, kept loaded.
///
/// The players are set up to be a sound effect and nothing more: on Android
/// the audio attributes are `USAGE_NOTIFICATION_EVENT` with the sonification
/// content type, so the sound goes out on the notification stream and follows
/// the ringer mode and Do Not Disturb like a notification does; the players
/// never request audio focus, so music and podcasts keep playing at full
/// volume. On iOS the audio session is left alone (no category change, no
/// activation), which leaves the system default, where the silent switch
/// mutes the clip. Whether music playing in another app is paused by that
/// default on iOS has not been tried.
class JustAudioSoundPlayer implements SoundPlayer {
  final _players = <UiSound, Future<AudioPlayer?>>{};

  Future<AudioPlayer?> _ready(UiSound sound) =>
      _players.putIfAbsent(sound, () async {
        try {
          final player = AudioPlayer(
            handleInterruptions: false,
            androidApplyAudioAttributes: false,
            handleAudioSessionActivation: false,
          );
          if (PlatformInfos.isAndroid) {
            await player.setAndroidAudioAttributes(
              const AndroidAudioAttributes(
                contentType: AndroidAudioContentType.sonification,
                usage: AndroidAudioUsage.notificationEvent,
              ),
            );
          }
          await player.setAsset(sound.asset);
          return player;
        } catch (e, s) {
          Logs().w('Unable to load the sound ${sound.file}', e, s);
          return null;
        }
      });

  @override
  Future<void> load(UiSound sound) async {
    await _ready(sound);
  }

  @override
  void play(UiSound sound) {
    _ready(sound)
        .then((player) async {
          if (player == null) return;
          await player.seek(Duration.zero);
          // Completes when the clip ends; nothing waits for that.
          unawaited(player.play());
        })
        .catchError((Object e, StackTrace s) {
          Logs().w('Unable to play the sound ${sound.file}', e, s);
        });
  }
}

/// The sounds of the chat, played at the moments `Haptics` is felt (see
/// `docs/sounds.md`). [AppSettings.uiSounds] turns all of it off. Sounds play
/// on phones only and only while the app is in the foreground. Typing
/// indicators, read receipts and edits never make one.
class UiSounds {
  /// The service the chat plays through. Tests may put another here.
  static UiSounds instance = UiSounds();

  final SoundPlayer _player;
  final DateTime Function() _now;
  final bool Function() _enabled;
  final bool Function() _supported;
  final bool Function() _foreground;
  DateTime? _lastIncoming;
  Future<void>? _warmUp;

  UiSounds({
    SoundPlayer? player,
    DateTime Function()? now,
    bool Function()? enabled,
    bool Function()? supported,
    bool Function()? foreground,
  }) : _player = player ?? JustAudioSoundPlayer(),
       _now = now ?? DateTime.now,
       _enabled = enabled ?? (() => AppSettings.uiSounds.value),
       _supported = supported ?? _onPhone,
       _foreground = foreground ?? _appInForeground;

  static bool _onPhone() =>
      !kIsWeb &&
      (defaultTargetPlatform == TargetPlatform.android ||
          defaultTargetPlatform == TargetPlatform.iOS);

  static bool _appInForeground() =>
      WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed;

  bool get _active => _supported() && _enabled() && _foreground();

  /// Loads every clip, once, so the first sound is not late. Safe to call
  /// again. Does nothing where nothing plays.
  Future<void> warmUp() {
    if (!_supported()) return Future.value();
    return _warmUp ??= Future.wait(
      UiSound.values.map(_player.load),
    ).then((_) {});
  }

  void _play(UiSound sound) => _player.play(sound);

  /// The user's message was handed to the send queue.
  void messageSent() {
    if (_active) _play(UiSound.messageSent);
  }

  /// A message from someone else arrived while its chat is open, at most
  /// once per [Haptics.incomingInterval] together with
  /// [reactionReceived].
  void messageReceivedInOpenChat() => _incoming(UiSound.messageReceived);

  /// Someone reacted with [key] to a message of the user's while its chat is
  /// open. Shares the throttle of [messageReceivedInOpenChat].
  void reactionReceived(String key) => _incoming(reactionSoundFor(key));

  /// The user picked the reaction [key].
  void reactionChosen(String key) {
    if (_active) _play(reactionSoundFor(key));
  }

  void _incoming(UiSound sound) {
    if (!_active) return;
    final now = _now();
    final last = _lastIncoming;
    if (last != null && now.difference(last) < Haptics.incomingInterval) {
      return;
    }
    _lastIncoming = now;
    _play(sound);
  }
}
