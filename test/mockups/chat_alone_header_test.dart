// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

// ignore_for_file: depend_on_referenced_packages

// Renders a chat on its own in a Windows main window too narrow for two
// columns (480 by 720 at 200%), light and dark, to
// build/chat_alone_header/<stage>_<theme>.png, and the same chat beside the
// list in a wide window to pane_<theme>.png. STAGE names the code being
// rendered (after by default); the after run puts before, after and the
// right pane side by side in compare_<theme>.png when before is there.
//
//   flutter test test/mockups/chat_alone_header_test.dart [--dart-define=STAGE=before]

import 'dart:io';
import 'dart:ui' as ui;

import 'package:fluffychat/config/routes.dart';
import 'package:fluffychat/config/themes.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pages/chat/chat.dart';
import 'package:fluffychat/utils/platform_infos.dart';
import 'package:fluffychat/widgets/matrix.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:image/image.dart' as img;
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../pages/chat_list/chat_list_fakes.dart';

const _out = 'build/chat_alone_header';
const _stage = String.fromEnvironment('STAGE', defaultValue: 'after');
const _seed = Color(0xFF1A5AD7);
const _dpr = 2.0;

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

void main() {
  late _Client client;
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
    client = await setUpFakeChatList<_Client>(
      'chat alone header render',
      create: (name, database) => _Client(name, database: database),
    );
    PlatformInfos.debugOperatingSystem = 'windows';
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

  /// The window, [size] logical pixels, open on the chat; the picture of
  /// what [crop] finds, or of the whole window.
  Future<img.Image> shoot(
    WidgetTester tester,
    Brightness brightness,
    Size size,
    String roomId, {
    Finder? crop,
  }) async {
    tester.view.physicalSize = size * _dpr;
    tester.view.devicePixelRatio = _dpr;
    final prefs = await SharedPreferences.getInstance();
    await tester.pumpWidget(
      RepaintBoundary(
        key: const ValueKey('shot'),
        child: Provider<MatrixState>.value(
          value: _Matrix(client, prefs),
          // As FluffyChatApp builds the main window.
          child: Builder(
            builder: (context) => MaterialApp.router(
              debugShowCheckedModeBanner: false,
              theme: FluffyThemes.buildTheme(context, brightness, _seed),
              localizationsDelegates: L10n.localizationsDelegates,
              supportedLocales: L10n.supportedLocales,
              routerConfig: GoRouter(
                initialLocation: '/rooms/$roomId',
                routes: AppRoutes.routes,
              ),
            ),
          ),
        ),
      ),
    );
    await settle(tester);
    await settle(tester);
    final area = crop == null ? null : tester.getRect(crop);
    final boundary = tester.renderObject<RenderRepaintBoundary>(
      find.byKey(const ValueKey('shot')),
    );
    final shot = await tester.runAsync(() async {
      final image = await boundary.toImage(pixelRatio: _dpr);
      final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
      image.dispose();
      final whole = img.decodePng(bytes!.buffer.asUint8List())!;
      if (area == null) return whole;
      return img.copyCrop(
        whole,
        x: (area.left * _dpr).round(),
        y: (area.top * _dpr).round(),
        width: (area.width * _dpr).round(),
        height: (area.height * _dpr).round(),
      );
    });
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 11));
    return shot!;
  }

  for (final brightness in Brightness.values) {
    testWidgets('$_stage ${brightness.name}', (tester) async {
      addTearDown(tester.view.reset);
      final room = addFakeChat(client, '!c$run:x', 'Squad Goals');
      room.setMessages([
        for (var i = 0; i < 16; i++)
          i.isEven ? 'Are we still on for later? ($i)' : 'Yes, see you there',
      ], partner: '@sam:x');
      final name = brightness.name;
      final alone = await shoot(
        tester,
        brightness,
        const Size(480, 720),
        room.id,
      );
      // The chat beside the list, cropped to the pane.
      final pane = await shoot(
        tester,
        brightness,
        const Size(1280, 720),
        room.id,
        crop: find.byType(ChatPageWithRoom),
      );
      await tester.runAsync(() async {
        Directory(_out).createSync(recursive: true);
        File(
          '$_out/${_stage}_$name.png',
        ).writeAsBytesSync(img.encodePng(alone));
        File('$_out/pane_$name.png').writeAsBytesSync(img.encodePng(pane));
        final before = File('$_out/before_$name.png');
        if (_stage != 'after' || !before.existsSync()) return;
        final panels = [
          img.decodePng(before.readAsBytesSync())!,
          alone,
          img.copyResize(pane, height: alone.height),
        ];
        const gap = 40;
        final sheet = img.Image(
          width:
              panels.fold<int>(0, (w, p) => w + p.width) +
              gap * (panels.length + 1),
          height: alone.height + 2 * gap,
        );
        img.fill(sheet, color: img.ColorRgb8(128, 128, 128));
        var x = gap;
        for (final panel in panels) {
          img.compositeImage(sheet, panel, dstX: x, dstY: gap);
          x += panel.width + gap;
        }
        File('$_out/compare_$name.png').writeAsBytesSync(img.encodePng(sheet));
      });
    });
  }
}
