// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

// ignore_for_file: depend_on_referenced_packages

// Renders the sign-in steps under the real Windows title bar (WindowsChrome)
// in a window 1440 by 810 at 200%, light and dark, to
// build/windows_onboarding_chrome/<stage>_<step>_<theme>.png: the welcome
// page and the server step ("Where is your account?"). STAGE names the code
// being rendered (after by default); the after run puts before and after
// one above the other in compare_<step>_<theme>.png when before is there.
//
//   flutter test test/mockups/windows_onboarding_chrome_test.dart [--dart-define=STAGE=before]

import 'dart:io';
import 'dart:ui' as ui;

import 'package:fluffychat/config/routes.dart';
import 'package:fluffychat/config/themes.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pages/intro/intro_page.dart';
import 'package:fluffychat/utils/platform_infos.dart';
import 'package:fluffychat/utils/windows_shell_ffi.dart';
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

const _out = 'build/windows_onboarding_chrome';
const _stage = String.fromEnvironment('STAGE', defaultValue: 'after');

class _Matrix extends FakeMatrix {
  _Matrix(super.fakeClient, super.prefs);

  @override
  bool get isMultiAccount => false;

  @override
  Matrix get widget => Matrix(clients: [fakeClient], store: prefs);
}

void main() {
  late FakeChatListClient client;

  setUpAll(() async {
    final loader = FontLoader('GoogleSansFlex');
    for (final weight in ['Regular', 'Medium', 'SemiBold', 'Bold']) {
      loader.addFont(
        Future.value(
          ByteData.sublistView(
            File(
              'assets/fonts/google_sans_flex/GoogleSansFlex-$weight.ttf',
            ).readAsBytesSync(),
          ),
        ),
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
    client = await setUpFakeChatList('windows onboarding chrome render');
    PlatformInfos.debugOperatingSystem = 'windows';
    IntroPage.morphed = true;
  });

  tearDown(() {
    PlatformInfos.debugOperatingSystem = null;
    tearDownFakeChatList(client);
  });

  for (final brightness in Brightness.values) {
    for (final (step, location) in [
      ('welcome', '/home'),
      ('server', '/home/sign_in'),
    ]) {
      testWidgets('$_stage $step ${brightness.name}', (tester) async {
        tester.view.physicalSize = const Size(2880, 1620);
        tester.view.devicePixelRatio = 2;
        addTearDown(tester.view.reset);
        final prefs = await SharedPreferences.getInstance();
        final router = GoRouter(
          initialLocation: location,
          routes: AppRoutes.routes,
        );
        await tester.pumpWidget(
          RepaintBoundary(
            key: const ValueKey('shot'),
            child: Provider<MatrixState>.value(
              value: _Matrix(client, prefs),
              child: Builder(
                builder: (context) => MaterialApp.router(
                  debugShowCheckedModeBanner: false,
                  theme: FluffyThemes.buildTheme(context, brightness),
                  localizationsDelegates: L10n.localizationsDelegates,
                  supportedLocales: L10n.supportedLocales,
                  routerConfig: router,
                  builder: (context, child) => WindowsChrome(
                    showChatList: () => router.go('/rooms'),
                    child: child!,
                  ),
                ),
              ),
            ),
          ),
        );
        for (var i = 0; i < 12; i++) {
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 20)),
          );
          await tester.pump(const Duration(milliseconds: 100));
        }
        final boundary = tester.renderObject<RenderRepaintBoundary>(
          find.byKey(const ValueKey('shot')),
        );
        final name = '${step}_${brightness.name}';
        await tester.runAsync(() async {
          final image = await boundary.toImage(pixelRatio: 1);
          final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
          image.dispose();
          final shot = img.decodePng(bytes!.buffer.asUint8List())!;
          Directory(_out).createSync(recursive: true);
          File(
            '$_out/${_stage}_$name.png',
          ).writeAsBytesSync(img.encodePng(shot));
          final before = File('$_out/before_$name.png');
          if (_stage != 'after' || !before.existsSync()) return;
          final top = img.decodePng(before.readAsBytesSync())!;
          const gap = 24;
          final sheet = img.Image(
            width: shot.width + 2 * gap,
            height: top.height + shot.height + 3 * gap,
          );
          img.fill(sheet, color: img.ColorRgb8(128, 128, 128));
          img.compositeImage(sheet, top, dstX: gap, dstY: gap);
          img.compositeImage(
            sheet,
            shot,
            dstX: gap,
            dstY: top.height + 2 * gap,
          );
          File(
            '$_out/compare_$name.png',
          ).writeAsBytesSync(img.encodePng(sheet));
        });
        await tester.pumpWidget(const SizedBox());
        await tester.pump(const Duration(seconds: 2));
      });
    }
  }
}
