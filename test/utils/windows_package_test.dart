// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

// ignore_for_file: depend_on_referenced_packages, invalid_use_of_visible_for_testing_member

import 'dart:ffi';
import 'dart:io';

import 'package:ffi/ffi.dart';
// The FFI side itself: the analyzer resolves windows_package.dart to the
// web stand-in.
import 'package:fluffychat/utils/windows_package_ffi.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:path_provider_windows/path_provider_windows.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_platform_interface.dart';
import 'package:shared_preferences_windows/shared_preferences_windows.dart';

/// Answers like GetCurrentPackageFullName in a process with no package.
int _unpackaged(Pointer<Uint32> length, Pointer<Utf16> name) =>
    appmodelErrorNoPackage;

/// Answers like GetCurrentPackageFamilyName in a packaged process: asked
/// with no buffer it gives the length the name needs, then fills a buffer of
/// that length.
int Function(Pointer<Uint32>, Pointer<Utf16>) _packaged(String value) =>
    (length, name) {
      if (name == nullptr || length.value < value.length + 1) {
        length.value = value.length + 1;
        return 122; // ERROR_INSUFFICIENT_BUFFER
      }
      final units = name.cast<Uint16>();
      for (var i = 0; i < value.length; i++) {
        units[i] = value.codeUnitAt(i);
      }
      units[value.length] = 0;
      return 0;
    };

const _family = '312.devLLC.Seam-MatrixMessenger_yk3j6z8415c6r';

void main() {
  tearDown(() {
    WindowsPackage.debugPackaged = null;
    WindowsPackage.debugFamilyName = null;
  });

  group('package identity', () {
    test('a process without a package has none', () {
      expect(hasPackageIdentity(_unpackaged), isFalse);
      expect(packageName(_unpackaged), isNull);
    });

    test('a packaged process reads its package name', () {
      expect(hasPackageIdentity(_packaged(_family)), isTrue);
      expect(packageName(_packaged(_family)), _family);
    });

    test(
      'the test runner itself is not packaged',
      () => expect(WindowsPackage.isPackaged, isFalse),
      skip: !Platform.isWindows,
    );
  });

  test('the package keeps its data in its own LocalState folder', () {
    expect(
      packageLocalState(
        localAppData: r'C:\Users\a\AppData\Local',
        familyName: _family,
      ),
      p.join(r'C:\Users\a\AppData\Local', 'Packages', _family, 'LocalState'),
    );
  });

  group('the data folder', () {
    late Directory base;
    late PathProviderPlatform pathProvider;
    late SharedPreferencesStorePlatform prefs;
    late SharedPreferencesAsyncPlatform? asyncPrefs;

    setUp(() {
      base = Directory.systemTemp.createTempSync('seam_package_');
      pathProvider = PathProviderPlatform.instance;
      prefs = SharedPreferencesStorePlatform.instance;
      asyncPrefs = SharedPreferencesAsyncPlatform.instance;
      SharedPreferencesStorePlatform.instance = SharedPreferencesWindows();
      SharedPreferencesAsyncPlatform.instance = SharedPreferencesAsyncWindows();
    });

    tearDown(() {
      PathProviderPlatform.instance = pathProvider;
      SharedPreferencesStorePlatform.instance = prefs;
      SharedPreferencesAsyncPlatform.instance = asyncPrefs;
      base.deleteSync(recursive: true);
    });

    test('of a packaged build is the package\'s own', () async {
      WindowsPackage.debugPackaged = true;
      WindowsPackage.debugFamilyName = _family;
      final folder = await usePackageDataFolder(localAppData: base.path);
      final localState = p.join(base.path, 'Packages', _family, 'LocalState');
      expect(folder, localState);
      expect(
        await PathProviderPlatform.instance.getApplicationSupportPath(),
        localState,
      );
      expect(Directory(localState).existsSync(), isTrue);

      // The settings file goes there too, not to the folder an unpackaged
      // Seam uses.
      final store =
          SharedPreferencesStorePlatform.instance as SharedPreferencesWindows;
      expect(await store.setValue('String', 'flutter.k', 'v'), isTrue);
      expect(
        File(p.join(localState, 'shared_preferences.json')).existsSync(),
        isTrue,
      );
      final async =
          SharedPreferencesAsyncPlatform.instance
              as SharedPreferencesAsyncWindows;
      expect(await async.pathProvider.getApplicationSupportPath(), localState);
    }, skip: !Platform.isWindows);

    test('of an unpackaged build is left alone', () async {
      WindowsPackage.debugPackaged = false;
      final before = PathProviderPlatform.instance;
      expect(await usePackageDataFolder(localAppData: base.path), isNull);
      expect(PathProviderPlatform.instance, same(before));
      final store =
          SharedPreferencesStorePlatform.instance as SharedPreferencesWindows;
      expect(store.pathProvider.runtimeType, PathProviderWindows);
      expect(Directory(p.join(base.path, 'Packages')).existsSync(), isFalse);
    }, skip: !Platform.isWindows);
  });
}
