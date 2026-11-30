// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

/// Runs before every test file (see flutter_test's `flutter_test_config.dart`).
///
/// Opening a chat gets its sound clips ready (`FeedbackCues.warmUp`), which
/// creates `just_audio` players. That plugin has no host side under
/// `flutter test`, so each player's own call to `disposeAllPlayers` would
/// fail with a MissingPluginException nothing can catch, and fail whichever
/// test opened a chat first. Answering the plugin's channel keeps those
/// players quiet. A test that asserts sounds hands `UiSounds` a fake
/// `SoundPlayer` and never reaches the channel; one that wants its own
/// handler sets it and wins.
Future<void> testExecutable(FutureOr<void> Function() testMain) async {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('com.ryanheise.just_audio.methods'),
          (_) async => <String, Object?>{},
        );
  });
  await testMain();
}
