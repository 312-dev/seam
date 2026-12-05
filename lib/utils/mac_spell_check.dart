// SPDX-FileCopyrightText: 2019-Present Christian Kußowski
// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:ui';

import 'package:fluffychat/utils/composer_native_menu.dart';
import 'package:flutter/services.dart';
import 'package:matrix/matrix.dart';

/// The macOS spell checker (`NSSpellChecker`) for the message input.
///
/// Flutter's macOS embedding has no spell check service of its own (only the
/// iOS one answers `flutter/spellcheck`), so the runner answers the app's
/// channel (macos/Runner/SpellCheckChannel.swift). The checker follows the
/// languages set in System Settings, Keyboard, Text Input, Spelling, as other
/// Mac apps do; it underlines misspellings only, not grammar.
///
/// `check` takes `[languageTag, text]` and answers a list of maps with
/// `startIndex`, `endIndex` (UTF-16 offsets, as Dart strings count) and
/// `suggestions`. `learn` adds a word to the user's dictionary, which every
/// app shares; `ignore` accepts it until Seam quits.
class MacSpellCheckService implements SpellCheckService, SpellCheckDictionary {
  MacSpellCheckService({MethodChannel? channel})
    : channel = channel ?? const MethodChannel(channelName);

  static const channelName = 'chat.fluffy.fluffychat/spell_check';

  /// The one the message input uses.
  static final instance = MacSpellCheckService();

  final MethodChannel channel;

  @override
  Future<List<SuggestionSpan>?> fetchSpellCheckSuggestions(
    Locale locale,
    String text,
  ) async {
    if (text.trim().isEmpty) return const [];
    final List<Object?> raw;
    try {
      raw =
          await channel.invokeMethod<List<Object?>>('check', [
            locale.toLanguageTag(),
            text,
          ]) ??
          const [];
    } on PlatformException catch (e) {
      Logs().w('macOS spell check failed', e);
      return null;
    } on MissingPluginException {
      return null;
    }
    return [
      for (final span in raw.cast<Map<Object?, Object?>>())
        SuggestionSpan(
          TextRange(
            start: span['startIndex'] as int,
            end: span['endIndex'] as int,
          ),
          (span['suggestions'] as List<Object?>).cast<String>(),
        ),
    ];
  }

  @override
  void add(String word) => _send('learn', word);

  @override
  void ignore(String word) => _send('ignore', word);

  void _send(String method, String word) {
    channel.invokeMethod<void>(method, word).catchError((Object e) {
      Logs().w('macOS spell checker refused "$method"', e);
    });
  }
}
