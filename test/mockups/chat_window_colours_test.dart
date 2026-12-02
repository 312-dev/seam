// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

// ignore_for_file: depend_on_referenced_packages

// Renders a chat window, 480 by 720 at 200%, light and dark, to
// build/chat_window_colours/<stage>_<theme>.png. The band across the top
// stands for the native title bar, in the caption colour the window was
// given. STAGE names the code being rendered (after by default); the after
// run puts before and after side by side in compare_<theme>.png when both
// are there.
//
//   flutter test test/mockups/chat_window_colours_test.dart [--dart-define=STAGE=before]

import 'dart:io';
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
import 'package:image/image.dart' as img;
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../pages/chat_list/chat_list_fakes.dart';
import '../utils/fake_chat_windows.dart';

const _out = 'build/chat_window_colours';
const _stage = String.fromEnvironment('STAGE', defaultValue: 'after');
const _seed = Color(0xFF1A5AD7);

class _Matrix extends FakeMatrix {
  _Matrix(super.fakeClient, super.prefs);

  @override
  bool get isMultiAccount => false;
}

void main() {
  late FakeChatListClient client;
  late FakeChatWindowBackend windows;
  var run = 0;

  setUpAll(() async {
    final loader = FontLoader('GoogleSansFlex');
    for (final weight in ['Regular', 'Medium', 'SemiBold', 'Bold']) {
      final file = File(
        'assets/fonts/google_sans_flex/GoogleSansFlex-$weight.ttf',
      );
      loader.addFont(
        Future.value(ByteData.sublistView(file.readAsBytesSync())),
      );
    }
    await loader.load();
    final icons = File(
      '${File(Platform.resolvedExecutable).parent.parent.parent.path}'
      '/material_fonts/MaterialIcons-Regular.otf',
    );
    await (FontLoader(
          'MaterialIcons',
        )..addFont(Future.value(ByteData.sublistView(icons.readAsBytesSync()))))
        .load();
  });

  setUp(() async {
    PlatformInfos.debugOperatingSystem = 'windows';
    client = await setUpFakeChatList('chat window colours render');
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
    testWidgets('$_stage ${brightness.name}', (tester) async {
      const dpr = 2.0;
      tester.view.physicalSize = const Size(480, 720) * dpr;
      tester.view.devicePixelRatio = dpr;
      addTearDown(tester.view.reset);
      final room = addFakeChat(client, '!grp$run:x', 'Payton Adams');
      room.setMessages([
        for (var i = 0; i < 12; i++)
          i.isEven ? 'Are we still on for later? ($i)' : 'Yes, see you there',
      ], partner: '@payton:x');
      final target = ChatWindowTarget.room(room.id);
      ChatWindows.instance.open(target, title: 'Payton Adams');
      final window = windows.windows.single;
      final prefs = await SharedPreferences.getInstance();
      await tester.pumpWidget(
        RepaintBoundary(
          key: const ValueKey('shot'),
          child: Provider<MatrixState>.value(
            value: _Matrix(client, prefs),
            child: ChatWindowScope(
              target: target,
              handle: window,
              child: Builder(
                builder: (context) => MaterialApp(
                  debugShowCheckedModeBanner: false,
                  theme: FluffyThemes.buildTheme(context, brightness, _seed),
                  localizationsDelegates: L10n.localizationsDelegates,
                  supportedLocales: L10n.supportedLocales,
                  builder: (context, child) => ChatWindowPane(child: child!),
                  home: ChatPage(roomId: room.id),
                ),
              ),
            ),
          ),
        ),
      );
      await settle(tester);
      await settle(tester);
      final caption = window.titleBarColors.last.caption;

      final boundary = tester.renderObject<RenderRepaintBoundary>(
        find.byKey(const ValueKey('shot')),
      );
      final name = brightness.name;
      await tester.runAsync(() async {
        final image = await boundary.toImage(pixelRatio: dpr);
        final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
        image.dispose();
        final page = img.decodePng(bytes!.buffer.asUint8List())!;
        // The native title bar, 32 high, in the caption colour.
        const bar = 32 * 2;
        final shot = img.Image(width: page.width, height: page.height + bar);
        img.fill(
          shot,
          color: img.ColorRgb8(
            (caption.r * 255).round(),
            (caption.g * 255).round(),
            (caption.b * 255).round(),
          ),
        );
        img.compositeImage(shot, page, dstY: bar);
        File('$_out/${_stage}_$name.png')
          ..createSync(recursive: true)
          ..writeAsBytesSync(img.encodePng(shot));
        final before = File('$_out/before_$name.png');
        if (_stage != 'after' || !before.existsSync()) return;
        final left = img.decodePng(before.readAsBytesSync())!;
        const gap = 40;
        final sheet = img.Image(
          width: left.width + shot.width + 3 * gap,
          height: left.height + 2 * gap,
        );
        img.fill(sheet, color: img.ColorRgb8(128, 128, 128));
        img.compositeImage(sheet, left, dstX: gap, dstY: gap);
        img.compositeImage(sheet, shot, dstX: left.width + 2 * gap, dstY: gap);
        File('$_out/compare_$name.png').writeAsBytesSync(img.encodePng(sheet));
      });
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 11));
    });
  }
}
