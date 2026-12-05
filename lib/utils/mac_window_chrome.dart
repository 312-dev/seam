// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:matrix/matrix.dart';

/// The macOS window has no title bar strip of its own: Seam's content fills
/// it, and the close, minimize and zoom buttons float over the top left
/// corner (macos/Runner/WindowChromeChannel.swift).
///
/// [titleBarHeight] is how much of the window's top those buttons take, in
/// the window's own points. It is 0 in full screen, where they slide away,
/// and follows the window as the runner reports each change.
abstract final class MacWindowChrome {
  static const _channel = MethodChannel('dev.threeonetwo.seam/window_chrome');

  /// The height of the band the window buttons float in, as last reported.
  static final titleBarHeight = ValueNotifier<double>(0);

  /// Asks the window for [titleBarHeight] and keeps it up to date.
  static Future<void> init() async {
    _channel.setMethodCallHandler((call) async {
      if (call.method == 'changed') _set(call.arguments);
    });
    try {
      _set(await _channel.invokeMethod<Object?>('titleBarHeight'));
    } catch (e, s) {
      Logs().w('Unable to read the height of the title bar', e, s);
    }
  }

  static void _set(Object? height) =>
      titleBarHeight.value = height is num ? height.toDouble() : 0;

  @visibleForTesting
  static void debugReset() {
    _channel.setMethodCallHandler(null);
    titleBarHeight.value = 0;
  }
}

/// Keeps [child] clear of the macOS window buttons: the band they float in
/// ([MacWindowChrome.titleBarHeight]) is added to the top padding of the
/// [MediaQuery], as a phone's status bar is. A page's header draws its
/// background up through the band and lays its content out below it.
///
/// Above the app's zoom, which rescales the padding with everything else, so
/// the band stays the height of the buttons at any zoom.
class MacTitleBarInset extends StatelessWidget {
  final Widget child;

  const MacTitleBarInset({required this.child, super.key});

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<double>(
    valueListenable: MacWindowChrome.titleBarHeight,
    child: child,
    builder: (context, height, child) {
      final data = MediaQuery.of(context);
      final top = EdgeInsets.only(top: height);
      return MediaQuery(
        data: data.copyWith(
          padding: data.padding + top,
          viewPadding: data.viewPadding + top,
        ),
        child: child!,
      );
    },
  );
}
