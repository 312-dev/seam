// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:fluffychat/utils/chat_windows/chat_windows.dart';
import 'package:fluffychat/utils/chat_windows/mac_main_window.dart';
import 'package:fluffychat/utils/chat_windows/macos_backend.dart';
import 'package:fluffychat/utils/platform_infos.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

/// Chat windows on macOS rest on a switch inside the Flutter engine that
/// the runner sets. Whatever goes wrong there, the app has to come up
/// without chat windows and with everything else as it was.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  final calls = <String>[];

  void answer(Object? Function(MethodCall call)? handler) {
    messenger.setMockMethodCallHandler(
      macChatWindowsChannel,
      handler == null
          ? null
          : (call) async {
              calls.add(call.method);
              return handler(call);
            },
    );
  }

  setUp(calls.clear);

  tearDown(() {
    answer(null);
    PlatformInfos.debugOperatingSystem = null;
    ChatWindows.instance.backend = null;
  });

  Future<bool> supported() async {
    ChatWindows.instance.backend = await MacosChatWindowBackend.prepare();
    return ChatWindows.instance.isSupported;
  }

  test('a runner that set the switch gives chat windows', () async {
    answer((_) => true);
    expect(await supported(), isTrue);
    expect(calls, ['prepare']);
  });

  test('an engine without the switch gives none', () async {
    answer((_) => false);
    expect(await supported(), isFalse);
  });

  test('a runner without the channel gives none', () async {
    expect(await supported(), isFalse);
  });

  test('a runner that fails gives none', () async {
    answer((_) => throw PlatformException(code: 'failed'));
    expect(await supported(), isFalse);
  });

  test('an answer that is no bool gives none', () async {
    answer((_) => null);
    expect(await supported(), isFalse);
  });

  group('the main window', () {
    test('is brought forward on macOS', () async {
      PlatformInfos.debugOperatingSystem = 'macos';
      answer((_) => null);
      await MacMainWindow.show();
      expect(calls, ['showMainWindow']);
    });

    test('is left to window_manager elsewhere', () async {
      PlatformInfos.debugOperatingSystem = 'windows';
      answer((_) => null);
      await MacMainWindow.show();
      expect(calls, isEmpty);
    });

    test('a runner without the channel is no error', () async {
      PlatformInfos.debugOperatingSystem = 'macos';
      await MacMainWindow.show();
    });
  });
}
