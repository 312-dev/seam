// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

// ignore_for_file: depend_on_referenced_packages

// Renders the real Windows title bar (WindowsChrome) over the chat list,
// light and dark, to build/title_bar_search_built/:
//
//   resize_<theme>.png  the bar from 1180 wide down to 380: the search pill
//                       narrows with the window, its hints fading out first,
//                       down to a round button that stays
//   open_<theme>.png    in a window 424 wide, the round button opened by a
//                       click (at rest, after 60, 140 and 240 ms, open at
//                       400 ms) and closed by Escape (after 80 and 160 ms,
//                       closed at 250 ms)
//
//   flutter test test/mockups/title_bar_search_built_test.dart

import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:fluffychat/config/themes.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pages/chat_list/chat_list.dart';
import 'package:fluffychat/pages/chat_list/title_bar_search.dart';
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

const _out = 'build/title_bar_search_built';
const _seed = Color(0xFF1A5AD7);
const _dpr = 2.0;

void main() {
  late FakeChatListClient client;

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
    client = await setUpFakeChatList('title bar search built');
    PlatformInfos.debugOperatingSystem = 'windows';
    const names = [
      'Alex Rivera',
      'Book club',
      'Jordan Lee',
      'Sam Patel',
      'Weekend hike',
      'Morgan Blake',
    ];
    for (final (i, name) in names.indexed) {
      addFakeChat(
        client,
        '!c$i:x',
        name,
        partner: i.isEven ? '@p$i:x' : null,
        lastMessageTime: DateTime(
          2026,
          12,
          2,
          18,
        ).subtract(Duration(minutes: 37 * i)),
      );
    }
  });

  tearDown(() {
    PlatformInfos.debugOperatingSystem = null;
    tearDownFakeChatList(client);
  });

  Future<void> show(
    WidgetTester tester,
    Brightness brightness,
    Size size,
  ) async {
    tester.view.physicalSize = size * _dpr;
    tester.view.devicePixelRatio = _dpr;
    final prefs = await SharedPreferences.getInstance();
    final router = GoRouter(
      initialLocation: '/rooms',
      routes: [
        GoRoute(
          path: '/rooms',
          builder: (context, state) => const ChatList(activeChat: null),
        ),
      ],
    );
    await tester.pumpWidget(
      RepaintBoundary(
        key: const ValueKey('shot'),
        child: Provider<MatrixState>.value(
          value: FakeMatrix(client, prefs),
          child: Builder(
            builder: (context) => MaterialApp.router(
              debugShowCheckedModeBanner: false,
              theme: FluffyThemes.buildTheme(context, brightness, _seed),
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
    for (var i = 0; i < 6; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 30)),
      );
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  Future<img.Image> capture(WidgetTester tester, double height) async {
    final boundary = tester.renderObject<RenderRepaintBoundary>(
      find.byKey(const ValueKey('shot')),
    );
    final shot = await tester.runAsync(() async {
      final image = await boundary.toImage(pixelRatio: _dpr);
      final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
      image.dispose();
      final whole = img.decodePng(bytes!.buffer.asUint8List())!;
      return img.copyCrop(
        whole,
        x: 0,
        y: 0,
        width: whole.width,
        height: (height * _dpr).round(),
      );
    });
    return shot!;
  }

  img.Image sheet(List<(String, img.Image)> rows, {required bool dark}) {
    const gap = 24;
    const label = 40;
    final out = img.Image(
      width: rows.map((r) => r.$2.width).reduce(math.max) + 2 * gap,
      height: rows.fold<int>(0, (h, r) => h + r.$2.height + label + gap) + gap,
    );
    img.fill(
      out,
      color: dark ? img.ColorRgb8(60, 60, 60) : img.ColorRgb8(200, 200, 200),
    );
    final ink = dark ? img.ColorRgb8(235, 235, 235) : img.ColorRgb8(20, 20, 20);
    var y = gap;
    for (final (text, row) in rows) {
      img.drawString(out, text, font: img.arial24, x: gap, y: y, color: ink);
      img.compositeImage(out, row, dstX: gap, dstY: y + label);
      y += row.height + label + gap;
    }
    return out;
  }

  void write(String name, img.Image image) {
    Directory(_out).createSync(recursive: true);
    File('$_out/$name.png').writeAsBytesSync(img.encodePng(image));
  }

  // Windows' ink ripple, not the sparkle tests otherwise draw for Android.
  final windows = TargetPlatformVariant.only(TargetPlatform.windows);

  for (final brightness in Brightness.values) {
    final name = brightness.name;
    final dark = brightness == Brightness.dark;

    testWidgets('resize, $name', (tester) async {
      addTearDown(tester.view.reset);
      final rows = <(String, img.Image)>[];
      for (final width in [
        1180.0,
        1179.0,
        1000.0,
        900.0,
        860.0,
        740.0,
        640.0,
        520.0,
        496.0,
        476.0,
        460.0,
        424.0,
        412.0,
        404.0,
        380.0,
      ]) {
        await show(tester, brightness, Size(width, 160));
        expect(tester.takeException(), isNull);
        // Two columns from 840 wide, the bar starting after the rail.
        final pill = WindowsChrome.searchWidth(
          width,
          barLeft: width >= 840 ? 80 : 0,
        );
        rows.add((
          '${width.round()} wide: pill ${pill.round()}',
          await capture(tester, WindowsChrome.height),
        ));
      }
      write('resize_$name', sheet(rows, dark: dark));
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 11));
    }, variant: windows);

    testWidgets('open and close, $name', (tester) async {
      addTearDown(tester.view.reset);
      await show(tester, brightness, const Size(424, 400));
      final frames = <(String, img.Image)>[
        ('rest', await capture(tester, 112)),
      ];
      await tester.tap(find.byType(TitleBarSearchField));
      await tester.pump();
      var at = 0;
      for (final ms in [60, 140, 240, 400]) {
        await tester.pump(Duration(milliseconds: ms - at));
        at = ms;
        frames.add((
          ms == 400 ? 'open, 400 ms' : 'opening, $ms ms',
          await capture(tester, 112),
        ));
      }
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pump();
      at = 0;
      for (final ms in [80, 160, 250]) {
        await tester.pump(Duration(milliseconds: ms - at));
        at = ms;
        frames.add((
          ms == 250 ? 'closed, 250 ms' : 'closing, $ms ms',
          await capture(tester, 112),
        ));
      }
      expect(tester.takeException(), isNull);
      write('open_$name', sheet(frames, dark: dark));
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 11));
    }, variant: windows);
  }
}
