// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:fluffychat/utils/platform_infos.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:matrix/matrix.dart';

/// Whether the connection in use is metered, from the platform
/// (`NetworkMetering.kt`, `AppDelegate.swift`). Only phones are asked;
/// elsewhere the connection counts as unmetered.
abstract class NetworkMetering {
  static const channel = MethodChannel('chat.fluffy.fluffychat/network');

  /// Replaces the platform's answer in tests.
  @visibleForTesting
  static Future<bool> Function()? debugIsMetered;

  /// Whether the connection is metered. A phone that does not answer counts
  /// as metered, so a setting that keeps downloads to Wi-Fi errs on saving
  /// data.
  static Future<bool> isMetered() async {
    final override = debugIsMetered;
    if (override != null) return override();
    if (!PlatformInfos.isMobile) return false;
    try {
      return await channel.invokeMethod<bool>('isMetered') ?? true;
    } on PlatformException catch (e) {
      Logs().d('Unable to tell whether the connection is metered', e);
      return true;
    } on MissingPluginException {
      return true;
    }
  }
}
