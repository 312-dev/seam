// SPDX-FileCopyrightText: 2019-Present Christian Kußowski
// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:io';

import 'package:fluffychat/config/setting_keys.dart';
import 'package:fluffychat/widgets/seam_about_dialog.dart';
import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:material_ui/material_ui.dart' as material show showDialog;
import 'package:package_info_plus/package_info_plus.dart';

abstract class PlatformInfos {
  /// The operating system the getters below answer for, named as
  /// [Platform.operatingSystem] names it. Null answers for the one the app
  /// runs on; a test sets it to run code as another platform runs it,
  /// whatever the test's host.
  @visibleForTesting
  static String? debugOperatingSystem;

  static String get _operatingSystem =>
      debugOperatingSystem ?? Platform.operatingSystem;

  static bool get isWeb => kIsWeb;
  static bool get isLinux => !kIsWeb && _operatingSystem == 'linux';
  static bool get isWindows => !kIsWeb && _operatingSystem == 'windows';
  static bool get isMacOS => !kIsWeb && _operatingSystem == 'macos';
  static bool get isIOS => !kIsWeb && _operatingSystem == 'ios';
  static bool get isAndroid => !kIsWeb && _operatingSystem == 'android';

  static bool get isCupertinoStyle => isIOS || isMacOS;

  static bool get isMobile => isAndroid || isIOS;

  /// For desktops which don't support ChachedNetworkImage yet
  static bool get isBetaDesktop => isWindows || isLinux;

  static bool get isDesktop => isLinux || isWindows || isMacOS;

  static bool get usesTouchscreen => !isMobile;

  /// Windows plays video through media_kit (see `main.dart`); Linux has no
  /// video_player backend.
  static bool get supportsVideoPlayer => !PlatformInfos.isLinux;

  static bool get supportsCustomImageResizer =>
      PlatformInfos.isWeb || PlatformInfos.isMobile;

  /// Web could also record in theory but currently creates broken opus
  static bool get platformCanRecord => (isMobile || isMacOS);

  static bool get supportsAppLock => (isMobile || isMacOS);

  static String get appDisplayName =>
      '${AppSettings.applicationName.value} ${isWeb ? 'web' : Platform.operatingSystem}${kReleaseMode ? '' : 'Debug'}';

  static Future<String> getVersion() async {
    var version = kIsWeb ? 'Web' : 'Unknown';
    try {
      version = (await PackageInfo.fromPlatform()).version;
    } catch (_) {}
    return version;
  }

  static Future<void> showDialog(BuildContext context) async {
    final version = await PlatformInfos.getVersion();
    if (!context.mounted) return;
    await material.showDialog(
      context: context,
      builder: (_) => SeamAboutDialog(version: version),
    );
  }
}
