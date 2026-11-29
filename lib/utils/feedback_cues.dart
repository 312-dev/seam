// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:fluffychat/utils/haptics.dart';
import 'package:fluffychat/utils/ui_sounds.dart';
import 'package:matrix/matrix.dart';

/// The one place the chat reports what happened, for [Haptics] to be felt and
/// [UiSounds] to be heard. Each has its own setting, so either can be off
/// while the other plays; the decision whether an incoming event earns a cue
/// at all is [Haptics.incomingCue], made once here for both. See
/// `docs/haptics.md` and `docs/sounds.md`.
class FeedbackCues {
  /// The service the chat reports to. Tests may put another here.
  static FeedbackCues instance = FeedbackCues();

  final Haptics? _haptics;
  final UiSounds? _sounds;
  final DateTime Function() _now;

  /// Without [haptics] or [sounds] it uses [Haptics.instance] and
  /// [UiSounds.instance] as they are when a cue happens.
  FeedbackCues({Haptics? haptics, UiSounds? sounds, DateTime Function()? now})
    : _haptics = haptics,
      _sounds = sounds,
      _now = now ?? DateTime.now;

  Haptics get _h => _haptics ?? Haptics.instance;
  UiSounds get _s => _sounds ?? UiSounds.instance;

  /// Gets the sound clips ready, so the first cue is not late. Safe to call
  /// whenever a chat opens.
  void warmUp() => _s.warmUp().ignore();

  /// The user's message was handed to the send queue. A haptic only: sending
  /// has no sound.
  void messageSent() => _h.messageSent();

  /// The user picked the reaction [key], by double tap, the reaction bar, the
  /// context menu or a tap on an existing reaction.
  void reactionChosen(String key) {
    _h.reactionChosen();
    _s.reactionChosen(key);
  }

  /// Reports [event], which just joined the open chat's timeline, when
  /// [Haptics.incomingCue] says it earns a cue.
  void eventArrived(
    Event event, {
    required bool timelineLive,
    Event? Function(String eventId)? lookup,
  }) {
    final cue = Haptics.incomingCue(
      event,
      timelineLive: timelineLive,
      now: _now(),
      lookup: lookup,
    );
    switch (cue) {
      case IncomingCue.message:
        _h.messageReceivedInOpenChat();
        _s.messageReceivedInOpenChat();
      case IncomingCue.reaction:
        _h.reactionReceived();
        _s.reactionReceived(reactionKeyOf(event));
      case null:
        break;
    }
  }

  /// The emoji or text of the `m.reaction` [event], empty when it has none.
  static String reactionKeyOf(Event event) =>
      event.content.tryGetMap<String, Object?>('m.relates_to')?['key']
          as String? ??
      '';
}
