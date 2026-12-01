// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:ffi';
import 'dart:io';

import 'package:ffi/ffi.dart';
import 'package:flutter/foundation.dart';
import 'package:matrix/matrix.dart';
import 'package:path/path.dart' as path;
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:path_provider_windows/path_provider_windows.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_platform_interface.dart';
import 'package:shared_preferences_windows/shared_preferences_windows.dart';

/// What GetCurrentPackageFullName and GetCurrentPackageFamilyName return in
/// a process without package identity (APPMODEL_ERROR_NO_PACKAGE).
const appmodelErrorNoPackage = 15700;

const _errorSuccess = 0;
const _errorInsufficientBuffer = 122;

/// `%LOCALAPPDATA%`, the known folder FOLDERID_LocalAppData.
Future<String?> _localAppData() =>
    PathProviderWindows().getPath('{F1B32785-6FBA-4FCF-9D55-7B8E7F157091}');

/// GetCurrentPackageFullName or GetCurrentPackageFamilyName of kernel32, or
/// a stand-in: writes the name into [name], a buffer of [length] UTF-16
/// units, and returns a Win32 error code. Asked with no buffer, it sets
/// [length] to the size the name needs.
typedef PackageNameCall =
    int Function(Pointer<Uint32> length, Pointer<Utf16> name);

typedef _NativePackageNameCall =
    Int32 Function(Pointer<Uint32> length, Pointer<Utf16> name);

PackageNameCall _kernel32(String function) => DynamicLibrary.open(
  'kernel32.dll',
).lookupFunction<_NativePackageNameCall, PackageNameCall>(function);

/// Whether the process has package identity, by the test the toast plugin
/// (flutter_local_notifications_windows) makes, so the two always agree:
/// anything but [appmodelErrorNoPackage] when asked for the name's length.
bool hasPackageIdentity(PackageNameCall call) {
  final length = calloc<Uint32>();
  try {
    return call(length, nullptr) != appmodelErrorNoPackage;
  } finally {
    calloc.free(length);
  }
}

/// The name [call] reads, or null without package identity or on error.
String? packageName(PackageNameCall call) {
  final length = calloc<Uint32>();
  try {
    if (call(length, nullptr) != _errorInsufficientBuffer) return null;
    final name = calloc<Uint16>(length.value).cast<Utf16>();
    try {
      if (call(length, name) != _errorSuccess) return null;
      return name.toDartString();
    } finally {
      calloc.free(name);
    }
  } finally {
    calloc.free(length);
  }
}

/// The package Seam runs from, if any. Only the Microsoft Store build (and a
/// side-loaded copy of it) is packaged; the installer and `flutter run` are
/// not.
abstract final class WindowsPackage {
  /// Stands in for the process's package identity in tests.
  @visibleForTesting
  static bool? debugPackaged;

  /// Stands in for [familyName] in tests.
  @visibleForTesting
  static String? debugFamilyName;

  static bool get isPackaged => debugPackaged ?? _isPackaged;

  static final bool _isPackaged =
      Platform.isWindows &&
      hasPackageIdentity(_kernel32('GetCurrentPackageFullName'));

  /// The package family name, `<identity name>_<publisher hash>`, which
  /// names the package's folders under `%LOCALAPPDATA%\Packages`.
  static String? get familyName => debugFamilyName ?? _familyName;

  static final String? _familyName = Platform.isWindows
      ? packageName(_kernel32('GetCurrentPackageFamilyName'))
      : null;
}

/// The package's own data folder, the one WinRT's
/// `ApplicationData.LocalFolder` names. Windows removes it when the app is
/// uninstalled or reset in Settings > Apps.
String packageLocalState({
  required String localAppData,
  required String familyName,
}) => path.join(localAppData, 'Packages', familyName, 'LocalState');

/// The app support folder is [_folder]; the other folders are as
/// path_provider_windows finds them.
class _PackagePathProvider extends PathProviderWindows {
  final String _folder;

  _PackagePathProvider(this._folder);

  @override
  Future<String?> getApplicationSupportPath() async {
    await Directory(_folder).create(recursive: true);
    return _folder;
  }
}

/// Keeps the data of the packaged build in the package's own folder
/// ([packageLocalState]) and returns it; returns null, changing nothing,
/// when Seam is not packaged. Called before anything opens the database or
/// the settings.
///
/// path_provider_windows names the app support folder after the version
/// resource of the executable (`%APPDATA%\threeonetwo\Seam`), which is the
/// same in both builds. Windows sends a packaged app's new files under
/// AppData to a private copy, but opens files that already exist there in
/// place, so on a PC that also has the direct download build the two would
/// share one database and its journal. The secure store finds the folder
/// through path_provider; shared_preferences_windows keeps a provider of its
/// own, which is replaced here.
Future<String?> usePackageDataFolder({String? localAppData}) async {
  if (!WindowsPackage.isPackaged) return null;
  final familyName = WindowsPackage.familyName;
  final base = localAppData ?? await _localAppData();
  if (familyName == null || base == null) {
    // Going on would open the folder the unpackaged build uses.
    throw StateError('No data folder for package $familyName under $base');
  }
  final folder = packageLocalState(localAppData: base, familyName: familyName);
  final provider = _PackagePathProvider(folder);
  PathProviderPlatform.instance = provider;
  final prefs = SharedPreferencesStorePlatform.instance;
  if (prefs is SharedPreferencesWindows) {
    // ignore: invalid_use_of_visible_for_testing_member
    prefs.pathProvider = provider;
  }
  final asyncPrefs = SharedPreferencesAsyncPlatform.instance;
  if (asyncPrefs is SharedPreferencesAsyncWindows) {
    // ignore: invalid_use_of_visible_for_testing_member
    asyncPrefs.pathProvider = provider;
  }
  Logs().i('Data of the packaged app', folder);
  return folder;
}
