// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';

import 'package:fluffychat/utils/media_load_watch.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
// ignore: depend_on_referenced_packages
import 'package:sqflite_common/utils/utils.dart' as sqflite_utils;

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
///
/// The chat list listens for shares from other apps wherever the main
/// window shows the share sheet, a Mac host among them, through the
/// receive_sharing_intent plugin, which has no host side under
/// `flutter test`. Its channels answer that nothing was shared; a test
/// that shares something sets `ReceiveSharingIntent.setMockValues`.
///
/// A picture or video load a test leaves running would keep
/// [MediaLoadWatch]'s report timer pending, which fails the test, so the
/// report's timer never fires here; that watch's own tests put real ones
/// back.
///
/// The Matrix SDK's database answers from another isolate, outside a widget
/// test's fake clock, and takes one query at a time. A query sent while an
/// earlier one is still out starts sqflite's 10 s lock warning timer, which
/// stays pending until that query's turn comes, so whether a test that loads
/// a picture or a member ends with it pending depends on how fast the host
/// answers. That warning is turned off here.
///
/// A test that installs its own binding cannot run under this file, which
/// installs the test binding first; it lives in a folder with its own
/// `flutter_test_config.dart` (test/zoom_binding/).
Future<void> testExecutable(FutureOr<void> Function() testMain) async {
  TestWidgetsFlutterBinding.ensureInitialized();
  MediaLoadWatch.makeTimer = (_, _) => _NeverTimer();
  // ignore: deprecated_member_use
  sqflite_utils.lockWarningDuration = null;
  setUpAll(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
      ..setMockMethodCallHandler(
        const MethodChannel('com.ryanheise.just_audio.methods'),
        (_) async => <String, Object?>{},
      )
      ..setMockMethodCallHandler(
        const MethodChannel('receive_sharing_intent/messages'),
        (_) async => null,
      )
      // An event channel's listen and cancel calls.
      ..setMockMethodCallHandler(
        const MethodChannel('receive_sharing_intent/events-media'),
        (_) async => null,
      );
  });
  await testMain();
}

class _NeverTimer implements Timer {
  @override
  bool get isActive => false;

  @override
  int get tick => 0;

  @override
  void cancel() {}
}
