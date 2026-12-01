// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:fluffychat/utils/platform_infos.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:go_router/go_router.dart';
import 'package:matrix/matrix.dart';

/// Sharing into Seam on Android: what another app shares opens in a sheet
/// over that app (`ShareSheetActivity`, a see-through window on the shared
/// engine), never in the main window.
///
/// While the sheet's window is open the router shows only the share page,
/// [route], which draws nothing but the sheet; the location the main window
/// had comes back when it closes.
abstract final class ShareSheet {
  static const _channel = MethodChannel('chat.fluffy.fluffychat/share_sheet');

  /// The page the router shows while the sheet's window is open.
  static const route = '/share';

  /// Whether the sheet's window is open.
  static final active = ValueNotifier<bool>(false);

  /// The conversation a Direct Share picked, as its shortcut ID: a room ID
  /// or `contact_<id>` for a merged contact. It starts in the To field.
  static String? target;

  /// Where the router was before the sheet opened.
  static String? _before;

  static void init(GoRouter router) {
    if (!PlatformInfos.isAndroid) return;
    _channel.setMethodCallHandler((call) async {
      switch (call.method) {
        case 'open':
          open(router, call.arguments as String?);
        case 'close':
          close(router);
      }
    });
    // A share that starts the app opens the sheet before this listens.
    _channel
        .invokeMethod<Map<Object?, Object?>>('pending')
        .then((pending) {
          if (pending != null) open(router, pending['target'] as String?);
        })
        .catchError((Object e, StackTrace s) {
          Logs().w('Unable to ask for an open share sheet', e, s);
        });
  }

  /// The sheet's window opened, for the Direct Share [target] if one.
  @visibleForTesting
  static void open(GoRouter router, String? target) {
    ShareSheet.target = target;
    if (!active.value) {
      final current = router.routerDelegate.currentConfiguration;
      _before = current.isEmpty ? null : current.uri.toString();
    }
    active.value = true;
    router.go(route);
  }

  /// The sheet's window closed: the router goes back to where it was.
  @visibleForTesting
  static void close(GoRouter router) {
    if (!active.value) return;
    active.value = false;
    target = null;
    router.go(_before ?? '/rooms');
    _before = null;
  }

  /// Where the router goes instead of [state]'s location, or null to go
  /// there: while the sheet's window is open the share page, whatever was
  /// asked for, so a link opened in the sheet (to a chat, say) leaves it as
  /// it is; while it is closed anywhere but the share page.
  static String? redirect(GoRouterState state) {
    final sharePage = state.uri.path == route;
    if (active.value) return sharePage ? null : route;
    return sharePage ? '/rooms' : null;
  }

  /// Closes the sheet's window, back to the app that shared.
  static Future<void> finish() => _invoke('finish');

  /// Shrinks the sheet's window to a strip at the bottom of the screen,
  /// [height] high above the navigation bar, for the confirmation of what
  /// was sent; touches outside it go to the app that shared.
  static Future<void> confirm(double height) => _invoke('confirm', height);

  /// Opens the chat at [route] in the main window and closes the sheet's.
  static Future<void> openChat(String route) => _invoke('openChat', route);

  static Future<void> _invoke(String method, [Object? arguments]) async {
    try {
      await _channel.invokeMethod<void>(method, arguments);
    } catch (e, s) {
      Logs().w('Share sheet: $method failed', e, s);
    }
  }
}
