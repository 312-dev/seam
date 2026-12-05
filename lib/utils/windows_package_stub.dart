// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/foundation.dart';

/// Web build stand-in for `windows_package_ffi.dart`, which needs
/// `dart:ffi`. The web app is never packaged.
abstract final class WindowsPackage {
  @visibleForTesting
  static bool? debugPackaged;

  @visibleForTesting
  static String? debugFamilyName;

  static bool get isPackaged => debugPackaged ?? false;

  static String? get familyName => debugFamilyName;
}

Future<String?> usePackageDataFolder({String? localAppData}) async => null;
