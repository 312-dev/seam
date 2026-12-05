// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

// The Microsoft Store package that `dart run scripts/make_msix.dart` builds
// with msix from the msix_config block in pubspec.yaml (see
// docs/windows-store.md).

import 'dart:io';

import 'package:fluffychat/config/app_config.dart';
import 'package:fluffychat/utils/windows_shell.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:yaml/yaml.dart';

void main() {
  final pubspec = loadYaml(File('pubspec.yaml').readAsStringSync()) as Map;
  final msix = pubspec['msix_config'] as Map;

  test('carries the identity Partner Center reserved', () {
    expect(msix['display_name'], 'Seam - Matrix Messenger');
    expect(msix['identity_name'], '312.devLLC.Seam-MatrixMessenger');
    expect(msix['publisher'], 'CN=21612B8F-9232-419D-9360-A6D3A32E6474');
    expect(msix['publisher_display_name'], '312.dev LLC');
  });

  test('takes its version from the app version, ending in .0', () {
    // msix turns version x.y.z+build into x.y.z.0, the form the Store wants.
    expect(msix.containsKey('msix_version'), isFalse);
    expect(pubspec['version'], matches(RegExp(r'^[1-9]\d*\.\d+\.\d+\+\d+$')));
  });

  test('builds one config into both the Store and the test package', () {
    // `--store` on the command line makes the Store package; `store: true`
    // here could not be turned off for the test-signed one.
    expect(msix.containsKey('store'), isFalse);
    // Signing the test package never adds a certificate to Windows.
    expect(msix['install_certificate'], isFalse);
    expect(msix['architecture'], 'x64');
  });

  test('declares only the capabilities the Windows app uses', () {
    // runFullTrust is added by msix itself. The app records no voice
    // messages, places no calls and shares no location on Windows.
    expect(msix['capabilities'], 'internetClient');
  });

  test('starts the app in the tray from its startup task', () {
    final task = msix['startup_task'] as Map;
    expect(task['parameters'], WindowsDesktop.startHiddenArgument);
    // uap10:Parameters, which carries them, needs Windows 10 2004.
    expect(msix['os_min_version'], '10.0.19041.0');
  });

  test('activates toasts through the class id the app registers', () {
    final toast = msix['toast_activator'] as Map;
    expect(toast['clsid'], AppConfig.windowsNotificationGuid);
    expect(toast['arguments'], '-ToastActivated');
  });

  test('opens matrix: links', () {
    expect(msix['protocol_activation'], 'matrix');
  });

  test('draws its tiles from the app icon', () {
    expect(File(msix['logo_path'] as String).existsSync(), isTrue);
  });
}
