// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:matrix/matrix.dart';

/// The macOS window's native full screen, which the media viewer turns on
/// and off (macos/Runner/FullScreenChannel.swift).
///
/// The window also enters and leaves full screen without the app: the green
/// window button, View, Enter Full Screen, and Control-Command-F. [isOn]
/// follows the window whichever way it changed, as the runner reports each
/// change.
abstract final class MacFullScreen {
  static const _channel = MethodChannel('chat.fluffy.fluffychat/full_screen');

  /// Whether the window is in full screen, as last reported.
  static final isOn = ValueNotifier<bool>(false);

  static bool _listening = false;

  static void _listen() {
    if (_listening) return;
    _listening = true;
    _channel.setMethodCallHandler((call) async {
      if (call.method == 'changed') isOn.value = call.arguments == true;
    });
  }

  /// Asks the window whether it is in full screen, and updates [isOn].
  static Future<bool> read() async {
    _listen();
    try {
      isOn.value = await _channel.invokeMethod<bool>('isOn') ?? false;
    } catch (e, s) {
      Logs().w('Unable to read whether the window is full screen', e, s);
    }
    return isOn.value;
  }

  /// Enters or leaves full screen. [isOn] changes once the window has.
  static Future<void> set(bool on) async {
    _listen();
    try {
      await _channel.invokeMethod<void>('set', on);
    } catch (e, s) {
      Logs().w('Unable to set full screen', e, s);
    }
  }

  @visibleForTesting
  static void debugReset() {
    _listening = false;
    isOn.value = false;
  }
}
