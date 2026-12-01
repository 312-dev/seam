// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';

/// Runs before the tests in this folder in place of test/flutter_test_config.dart,
/// which installs the test binding. These tests install the app's own
/// binding (ZoomWidgetsFlutterBinding), and a process holds one binding.
Future<void> testExecutable(FutureOr<void> Function() testMain) async {
  await testMain();
}
