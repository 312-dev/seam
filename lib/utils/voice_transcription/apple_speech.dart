// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/services.dart';

enum TranscriptionUnavailableReason {
  /// The user refused speech recognition for the app.
  denied,

  /// Speech recognition is blocked on the device (Screen Time, a profile).
  restricted,

  /// None of the user's languages can be recognized on the device.
  language,
}

/// Transcription cannot run here; the transcript button explains why.
class TranscriptionUnavailableException implements Exception {
  final TranscriptionUnavailableReason reason;

  /// For [TranscriptionUnavailableReason.language], the user's first
  /// preferred language, as a locale identifier.
  final String? language;

  const TranscriptionUnavailableException(this.reason, {this.language});

  @override
  String toString() => 'TranscriptionUnavailableException($reason, $language)';
}

/// Voice message transcription on iOS and macOS through Apple's Speech
/// framework, on the device only (`ios/Runner/VoiceTranscription.swift`,
/// which the macOS app compiles too).
///
/// The first transcript asks for speech recognition permission. The native
/// side picks the first of the user's preferred languages that the device
/// recognizes without a network and never falls back to Apple's servers.
abstract final class AppleSpeech {
  static const channel = MethodChannel('chat.fluffy.fluffychat/transcription');

  /// Transcribes the audio file at [path]; an empty string means no speech.
  static Future<String> transcribe(String path) async {
    try {
      return await channel.invokeMethod<String>('transcribe', {'path': path}) ??
          '';
    } on PlatformException catch (e) {
      final reason = switch (e.code) {
        'denied' => TranscriptionUnavailableReason.denied,
        'restricted' => TranscriptionUnavailableReason.restricted,
        'unavailable' => TranscriptionUnavailableReason.language,
        _ => null,
      };
      if (reason == null) rethrow;
      throw TranscriptionUnavailableException(
        reason,
        language: e.details as String?,
      );
    }
  }
}
