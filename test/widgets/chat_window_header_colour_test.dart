// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

// ignore_for_file: depend_on_referenced_packages

import 'dart:ui' as ui;

import 'package:fluffychat/config/routes.dart';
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
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../pages/chat_list/chat_list_fakes.dart';
import '../utils/fake_chat_windows.dart';

class _Client extends FakeChatListClient {
  _Client(super.clientName, {required super.database});

  @override
  bool isLogged() => true;
}

class _Matrix extends FakeMatrix {
  _Matrix(super.fakeClient, super.prefs);

  @override
  bool get isMultiAccount => false;

  @override
  Matrix get widget => Matrix(clients: [fakeClient], store: prefs);
}

const _seed = Color(0xFF1A5AD7);

/// On desktop a chat's header is the right pane's colour wherever the chat
/// shows: beside the chat list, in a chat window, and on its own in a main
/// window too narrow for two columns.
void main() {
  late _Client client;
  late FakeChatWindowBackend windows;
  var run = 0;

  setUp(() async {
    client = await setUpFakeChatList<_Client>(
      'chat window header',
      create: (name, database) => _Client(name, database: database),
    );
    PlatformInfos.debugOperatingSystem = 'windows';
    windows = installFakeChatWindows();
    run++;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMessageHandler(
          'dev.flutter.pigeon.wakelock_plus_platform_interface.WakelockPlusApi.toggle',
          (_) async =>
              const StandardMessageCodec().encodeMessage(<Object?>[null]),
        );
  });

  tearDown(() {
    PlatformInfos.debugOperatingSystem = null;
    removeFakeChatWindows();
    tearDownFakeChatList(client);
  });

  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 8; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 40)),
      );
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  /// The colour of the chat's header, right of its title, and the caption
  /// colour a chat window's title bar was given.
  Future<({Color header, Color? caption})> render(
    WidgetTester tester, {
    required Brightness brightness,
    required bool inChatWindow,
    required int messages,
    bool narrowMain = false,
  }) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = inChatWindow || narrowMain
        ? const Size(480, 720)
        : const Size(1280, 720);
    addTearDown(tester.view.reset);
    final room = addFakeChat(client, '!c$run:x', 'Squad Goals');
    room.setMessages([
      for (var i = 0; i < messages; i++) 'Message $i',
    ], partner: '@sam:x');
    final prefs = await SharedPreferences.getInstance();
    FakeChatWindow? window;
    Widget app;
    if (inChatWindow) {
      final target = ChatWindowTarget.room(room.id);
      ChatWindows.instance.open(target, title: 'Squad Goals');
      window = windows.windows.single;
      // As _ChatWindowApp builds it.
      app = ChatWindowScope(
        target: target,
        handle: window,
        child: Builder(
          builder: (context) => MaterialApp.router(
            theme: FluffyThemes.buildTheme(context, brightness, _seed),
            localizationsDelegates: L10n.localizationsDelegates,
            supportedLocales: L10n.supportedLocales,
            builder: (context, child) => ChatWindowPane(child: child!),
            routerConfig: GoRouter(
              initialLocation: '/rooms/${room.id}',
              routes: AppRoutes.routes,
            ),
          ),
        ),
      );
    } else {
      // As FluffyChatApp builds the main window.
      app = Builder(
        builder: (context) => MaterialApp.router(
          theme: FluffyThemes.buildTheme(context, brightness, _seed),
          localizationsDelegates: L10n.localizationsDelegates,
          supportedLocales: L10n.supportedLocales,
          routerConfig: GoRouter(
            initialLocation: '/rooms/${room.id}',
            routes: AppRoutes.routes,
          ),
        ),
      );
    }
    await tester.pumpWidget(
      RepaintBoundary(
        key: const ValueKey('shot'),
        child: Provider<MatrixState>.value(
          value: _Matrix(client, prefs),
          child: app,
        ),
      ),
    );
    await settle(tester);
    await settle(tester);

    final bar = find.descendant(
      of: find.byType(ChatPageWithRoom),
      matching: find.byType(AppBar),
    );
    final title = find.descendant(of: bar, matching: find.text('Squad Goals'));
    final at = Offset(
      tester.getRect(title).right + 12,
      tester.getRect(bar).center.dy,
    );
    final boundary = tester.renderObject<RenderRepaintBoundary>(
      find.byKey(const ValueKey('shot')),
    );
    final header = await tester.runAsync(() async {
      final image = await boundary.toImage();
      final data = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
      final i = (at.dy.round() * image.width + at.dx.round()) * 4;
      image.dispose();
      return Color.fromARGB(
        data!.getUint8(i + 3),
        data.getUint8(i),
        data.getUint8(i + 1),
        data.getUint8(i + 2),
      );
    });
    return (
      header: header!,
      caption: window?.titleBarColors.lastOrNull?.caption,
    );
  }

  for (final brightness in Brightness.values) {
    // One message leaves the bar clear; forty run under it, which tints a
    // Material 3 app bar that has a surface tint.
    for (final messages in [1, 40]) {
      testWidgets(
        '${brightness.name}, ${messages == 1 ? 'nothing' : 'the '
                  'timeline'} under the header: a chat window and a chat alone in a '
        'narrow main window match the right pane',
        (tester) async {
          Future<({Color header, Color? caption})> shot({
            bool inChatWindow = false,
            bool narrowMain = false,
          }) async {
            final result = await render(
              tester,
              brightness: brightness,
              inChatWindow: inChatWindow,
              narrowMain: narrowMain,
              messages: messages,
            );
            await tester.pumpWidget(const SizedBox());
            await tester.pump(const Duration(seconds: 11));
            return result;
          }

          final pane = (await shot()).header;
          final window = await shot(inChatWindow: true);
          final alone = (await shot(narrowMain: true)).header;
          expect(window.header, pane, reason: 'the chat window\'s header');
          expect(window.caption, pane, reason: 'the chat window\'s title bar');
          expect(alone, pane, reason: 'the narrow main window\'s chat header');
        },
      );
    }
  }
}
