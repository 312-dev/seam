// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:fluffychat/utils/platform_infos.dart';
import 'package:flutter/services.dart';
import 'package:matrix/matrix.dart';

/// The runner's side of chat windows on macOS
/// (macos/Runner/ChatWindowsChannel.swift).
const macChatWindowsChannel = MethodChannel(
  'dev.threeonetwo.seam/chat_windows',
);

/// The Mac app's main window, for a chat window that sends a page to it.
abstract class MacMainWindow {
  /// Brings the main window to the front, out of the Dock if it was
  /// minimized. Does nothing on other platforms.
  static Future<void> show() async {
    if (!PlatformInfos.isMacOS) return;
    try {
      await macChatWindowsChannel.invokeMethod<void>('showMainWindow');
    } on MissingPluginException {
      // A runner without the channel.
    } catch (e, s) {
      Logs().w('Unable to show the main window', e, s);
    }
  }
}
