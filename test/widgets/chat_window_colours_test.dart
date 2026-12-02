// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

// ignore_for_file: depend_on_referenced_packages

import 'dart:ui' as ui;

import 'package:fluffychat/config/themes.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pages/chat/chat.dart';
import 'package:fluffychat/utils/chat_windows/chat_windows.dart';
import 'package:fluffychat/utils/platform_infos.dart';
import 'package:fluffychat/widgets/chat_windows_host.dart';
import 'package:fluffychat/widgets/matrix.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../pages/chat_list/chat_list_fakes.dart';
import '../utils/fake_chat_windows.dart';

class _Matrix extends FakeMatrix {
  _Matrix(super.fakeClient, super.prefs);

  @override
  bool get isMultiAccount => false;
}

/// A chat window looks as the main window's chat pane does: its header and
/// background in the pane's colour (FluffyThemes.cardPaneTheme), and its
/// native title bar in that colour too.
void main() {
  late FakeChatListClient client;
  late FakeChatWindowBackend windows;
  var run = 0;

  setUp(() async {
    PlatformInfos.debugOperatingSystem = 'windows';
    client = await setUpFakeChatList('chat window colours');
    windows = installFakeChatWindows();
    run++;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMessageHandler(
          'dev.flutter.pigeon.wakelock_plus_platform_interface.WakelockPlusApi.toggle',
          (_) async =>
              const StandardMessageCodec().encodeMessage(<Object?>[null]),
        );
  });

  tearDown(() async {
    PlatformInfos.debugOperatingSystem = null;
    removeFakeChatWindows();
    tearDownFakeChatList(client);
  });

  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 6; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)),
      );
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  for (final brightness in Brightness.values) {
    testWidgets('in ${brightness.name} mode the header, the background and '
        'the title bar are the chat pane\'s colour', (tester) async {
      tester.view.physicalSize = const Size(480, 720);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final room = addFakeChat(client, '!grp$run:x', 'Squad Goals');
      // Enough history to run under the header, as a chat's does.
      room.setMessages([
        for (var i = 0; i < 30; i++) 'Message $i',
      ], partner: '@sam:x');
      final target = ChatWindowTarget.room(room.id);
      ChatWindows.instance.open(target, title: 'Squad Goals');
      final window = windows.windows.single;
      final prefs = await SharedPreferences.getInstance();
      late ThemeData theme;
      await tester.pumpWidget(
        RepaintBoundary(
          key: const ValueKey('shot'),
          child: Provider<MatrixState>.value(
            value: _Matrix(client, prefs),
            child: ChatWindowScope(
              target: target,
              handle: window,
              child: Builder(
                builder: (context) {
                  // The window's app, as the main window's theme builds it
                  // at this size.
                  theme = FluffyThemes.buildTheme(context, brightness);
                  return MaterialApp(
                    theme: theme,
                    localizationsDelegates: L10n.localizationsDelegates,
                    supportedLocales: L10n.supportedLocales,
                    builder: (context, child) => ChatWindowPane(child: child!),
                    home: ChatPage(roomId: room.id),
                  );
                },
              ),
            ),
          ),
        ),
      );
      await settle(tester);
      await settle(tester);

      final pane = FluffyThemes.cardPaneTheme(theme).colorScheme;

      final boundary = tester.renderObject<RenderRepaintBoundary>(
        find.byKey(const ValueKey('shot')),
      );
      final pixels = await tester.runAsync(() async {
        final image = await boundary.toImage();
        final data = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
        final width = image.width;
        image.dispose();
        Color at(int x, int y) {
          final i = (y * width + x) * 4;
          return Color.fromARGB(
            data!.getUint8(i + 3),
            data.getUint8(i),
            data.getUint8(i + 1),
            data.getUint8(i + 2),
          );
        }

        // The header, right of the title and left of the actions; the
        // background, between the bubbles on the left and right.
        final header = tester.getRect(find.byType(AppBar));
        final title = tester.getRect(
          find.descendant(
            of: find.byType(AppBar),
            matching: find.text('Squad Goals'),
          ),
        );
        return (
          header: at(title.right.round() + 8, header.center.dy.round()),
          background: at(240, header.bottom.round() + 120),
        );
      });
      expect(pixels!.header, pane.surface, reason: 'the header');
      expect(pixels.background, pane.surface, reason: 'the background');

      expect(window.titleBarColors, isNotEmpty);
      final titleBar = window.titleBarColors.last;
      expect(titleBar.caption, pane.surface, reason: 'the title bar');
      expect(titleBar.text, pane.onSurface, reason: 'the title bar text');
      expect(titleBar.brightness, brightness);
    });
  }
}
