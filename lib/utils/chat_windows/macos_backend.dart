// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

// Flutter's windowing API is experimental and internal: it lives under
// `src/` and is gated by a feature flag.
// ignore_for_file: implementation_imports, invalid_use_of_internal_member

import 'dart:ui' show Brightness, Color, FlutterView, Size;

import 'package:fluffychat/utils/chat_windows/chat_windows.dart';
import 'package:fluffychat/utils/chat_windows/mac_main_window.dart';
import 'package:flutter/services.dart';
import 'package:flutter/src/foundation/_features.dart' as features;
import 'package:flutter/src/widgets/_window.dart';
import 'package:flutter/src/widgets/_window_macos.dart';
import 'package:matrix/matrix.dart';

/// Opens chat windows through the macOS engine's windowing API, in this
/// engine and isolate, so every window shares the app's Matrix clients.
///
/// The engine draws more than the main window's view only once the runner
/// has allowed it (macos/Runner/ChatWindowsChannel.swift); [prepare] answers
/// null where it cannot, and the Mac then has no chat windows.
///
/// As on Windows, the app is built without the `enable-windowing` flag, and
/// its runtime switch, [features.isWindowingEnabled], is on only while the
/// windowing objects are constructed.
class MacosChatWindowBackend implements ChatWindowBackend {
  MacosChatWindowBackend._();

  WindowingOwnerMacOS? _owner;

  /// The backend, or null when the runner cannot let the engine draw more
  /// views (a Flutter engine whose internals differ, or no handler).
  static Future<ChatWindowBackend?> prepare() async {
    try {
      final prepared = await macChatWindowsChannel.invokeMethod<bool>(
        'prepare',
      );
      if (prepared == true) return MacosChatWindowBackend._();
    } on MissingPluginException {
      // A runner without the channel.
    } catch (e, s) {
      Logs().w('Unable to prepare chat windows', e, s);
    }
    return null;
  }

  static T _withWindowing<T>(T Function() create) {
    final enabled = features.isWindowingEnabled;
    features.isWindowingEnabled = true;
    try {
      return create();
    } finally {
      features.isWindowingEnabled = enabled;
    }
  }

  @override
  ChatWindowHandle create({
    required Size size,
    required String title,
    required VoidCallback onCloseRequested,
    required VoidCallback onDestroyed,
    required VoidCallback onChanged,
  }) {
    final owner = _owner ??= _withWindowing<WindowingOwnerMacOS>(
      WindowingOwnerMacOS.new,
    );
    final controller = _withWindowing(
      () => RegularWindowControllerMacOS(
        owner: owner,
        delegate: _Delegate(onCloseRequested, onDestroyed),
        size: size,
        title: title,
      ),
    );
    // AppKit opens every window of a size at one spot.
    macChatWindowsChannel.invokeMethod<void>('place', {
      'window': controller.windowHandle.address,
    });
    controller.addListener(onChanged);
    return _MacosChatWindow(controller);
  }
}

/// Hands the window's close request and destruction to [ChatWindows]. The
/// mixin's own implementations are not called: they throw while the
/// windowing flag is off.
class _Delegate with RegularWindowControllerDelegate {
  final VoidCallback onCloseRequested;
  final VoidCallback onDestroyed;

  _Delegate(this.onCloseRequested, this.onDestroyed);

  @override
  void onWindowCloseRequested(RegularWindowController controller) =>
      onCloseRequested();

  @override
  void onWindowDestroyed() => onDestroyed();
}

class _MacosChatWindow implements ChatWindowHandle {
  final RegularWindowControllerMacOS controller;

  _MacosChatWindow(this.controller);

  String? _lastTitleBar;

  @override
  FlutterView get view => controller.rootView;

  @override
  Size get contentSize => controller.contentSize;

  @override
  bool get isMinimized => controller.isMinimized;

  /// Zoomed or full screen: neither is a size to open the next window at.
  @override
  bool get isMaximized => controller.isMaximized || controller.isFullscreen;

  @override
  void focus() {
    if (controller.isMinimized) controller.setMinimized(false);
    controller.activate();
  }

  @override
  void setTitleBarColors({
    required Brightness brightness,
    required Color caption,
    required Color text,
  }) {
    // AppKit picks the title's colour from the appearance, so [text] has no
    // use here.
    final key = '$brightness ${caption.toARGB32()}';
    if (key == _lastTitleBar) return;
    _lastTitleBar = key;
    macChatWindowsChannel.invokeMethod<void>('setTitleBar', {
      'window': controller.windowHandle.address,
      'dark': brightness == Brightness.dark,
      'color': caption.toARGB32(),
    });
  }

  @override
  void destroy() => controller.destroy();
}
