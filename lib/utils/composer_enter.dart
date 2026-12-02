// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:fluffychat/config/setting_keys.dart';
import 'package:fluffychat/utils/platform_infos.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// What Enter does in a message composer: sends the message, or leaves the
/// key to the text field, which starts a new line. Shift+Enter always
/// starts a new line.
///
/// On Android a physical keyboard follows
/// [AppSettings.physicalKeyboardEnterSends] and the on-screen keyboard
/// follows [AppSettings.sendOnEnter]. Elsewhere every Enter follows
/// [AppSettings.sendOnEnter].
abstract final class ComposerEnter {
  /// Set by tests to act as on Android off it; null asks the platform.
  @visibleForTesting
  static bool? debugIsAndroid;

  static bool get _isAndroid => debugIsAndroid ?? PlatformInfos.isAndroid;

  /// Whether [event] is Enter, on the main keys or the number pad.
  static bool isEnter(KeyEvent event) =>
      event.logicalKey == LogicalKeyboardKey.enter ||
      event.logicalKey == LogicalKeyboardKey.numpadEnter;

  /// Whether [event], an Enter on Android, came from a physical keyboard.
  ///
  /// Android gives a physical key its scan code, which Flutter's engine maps
  /// to the USB HID key: [PhysicalKeyboardKey.enter] or
  /// [PhysicalKeyboardKey.numpadEnter]. An on-screen keyboard can send
  /// Enter as a key event too, through InputConnection.sendKeyEvent, as
  /// InputMethodService.sendKeyChar('\n') does in a field with no Enter
  /// action, such as a multiline one. Such an event has no scan code, and
  /// the engine keys it by its key code in the Android plane instead
  /// (KeyEmbedderResponder.getPhysicalKey), so it is not taken for a
  /// physical keyboard's.
  static bool fromPhysicalKeyboard(KeyEvent event) =>
      event.physicalKey == PhysicalKeyboardKey.enter ||
      event.physicalKey == PhysicalKeyboardKey.numpadEnter;

  /// Whether [event] sends the message rather than starting a new line.
  static bool sends(KeyEvent event) {
    if (HardwareKeyboard.instance.isShiftPressed || !isEnter(event)) {
      return false;
    }
    if (_isAndroid && fromPhysicalKeyboard(event)) {
      return AppSettings.physicalKeyboardEnterSends.value;
    }
    return AppSettings.sendOnEnter.value;
  }
}
