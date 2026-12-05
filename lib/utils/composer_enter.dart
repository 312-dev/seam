// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:fluffychat/config/setting_keys.dart';
import 'package:fluffychat/utils/platform_infos.dart';
import 'package:flutter/services.dart';

/// What Enter does in a message composer: sends the message, or leaves the
/// key to the text field, which starts a new line. Shift+Enter always
/// starts a new line.
///
/// On Android and iOS a physical keyboard follows
/// [AppSettings.physicalKeyboardEnterSends] and the on-screen keyboard
/// follows [AppSettings.sendOnEnter]. Elsewhere every Enter follows
/// [AppSettings.sendOnEnter].
abstract final class ComposerEnter {
  /// Whether a physical keyboard's Enter follows its own switch,
  /// [AppSettings.physicalKeyboardEnterSends].
  static bool get physicalKeyboardHasOwnSwitch =>
      PlatformInfos.isAndroid || PlatformInfos.isIOS;

  /// Whether [event] is Enter, on the main keys or the number pad.
  static bool isEnter(KeyEvent event) =>
      event.logicalKey == LogicalKeyboardKey.enter ||
      event.logicalKey == LogicalKeyboardKey.numpadEnter;

  /// Whether [event], an Enter on Android or iOS, came from a physical
  /// keyboard.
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
  ///
  /// iOS sends Flutter a key event only for a key of a hardware keyboard (a
  /// UIPress, which the engine keys by its USB HID usage), so every Enter
  /// there is a physical one. The on-screen keyboard's Return is no key
  /// event at all: it reaches the text field as a typed line break, or as
  /// the field's text input action when it has one (FlutterTextInputView's
  /// shouldChangeTextInRange:replacementText:).
  static bool fromPhysicalKeyboard(KeyEvent event) =>
      event.physicalKey == PhysicalKeyboardKey.enter ||
      event.physicalKey == PhysicalKeyboardKey.numpadEnter;

  /// Whether the composer has to type the line break of [event], an Enter
  /// that does not send, itself, rather than leave the key to the text
  /// field whose text input action is [fieldAction].
  ///
  /// On iOS UIKit gives a hardware Return the app leaves alone to the text
  /// field as a typed line break, and Flutter's text input turns a typed
  /// line break into the field's text input action when that is anything
  /// but a new line (FlutterTextInputView's
  /// shouldChangeTextInRange:replacementText:). With Send on enter on, the
  /// composer's action sends, so a Return that should start a new line
  /// would send. While text is being composed (marked text, as a Japanese
  /// input method leaves it) the key stays with UIKit, which takes Return
  /// to confirm the text.
  static bool typesLineBreak(
    KeyEvent event,
    TextInputAction? fieldAction,
    TextEditingValue value,
  ) =>
      PlatformInfos.isIOS &&
      fromPhysicalKeyboard(event) &&
      fieldAction != null &&
      fieldAction != TextInputAction.newline &&
      !value.composing.isValid;

  /// Whether [event] sends the message rather than starting a new line.
  static bool sends(KeyEvent event) {
    if (HardwareKeyboard.instance.isShiftPressed || !isEnter(event)) {
      return false;
    }
    if (physicalKeyboardHasOwnSwitch && fromPhysicalKeyboard(event)) {
      return AppSettings.physicalKeyboardEnterSends.value;
    }
    return AppSettings.sendOnEnter.value;
  }
}
