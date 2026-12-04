// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

// ignore_for_file: depend_on_referenced_packages

// Renders the app's title bar as a GNOME desktop gets it (WindowsChrome with
// LinuxTitleBar drawn) over the chat list, light and dark, to
// build/linux_title_bar_built/layouts_<theme>.png: Ubuntu's layout
// (":minimize,maximize,close"), GNOME's ("appmenu:close") and the buttons at
// the left ("close,minimize,maximize:", and close alone), each two columns
// wide and one column narrow, normal and maximized. Buttons at the left sit
// over the rail's column, its tiles starting below the bar.
//
//   flutter test test/mockups/linux_title_bar_built_test.dart

import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:fluffychat/config/themes.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pages/chat_list/chat_list.dart';
import 'package:fluffychat/pages/chat_list/navi_rail_item.dart';
import 'package:fluffychat/utils/linux_title_bar.dart';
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

const _out = 'build/linux_title_bar_built';
const _seed = Color(0xFF1A5AD7);
const _dpr = 2.0;

void main() {
  late FakeChatListClient client;
  var maximized = false;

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
    client = await setUpFakeChatList('linux title bar built');
    PlatformInfos.debugOperatingSystem = 'linux';
    LinuxTitleBar.debugDrawn = true;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('window_manager'),
          (call) async => call.method == 'isMaximized' ? maximized : null,
        );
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
    LinuxTitleBar.debugDrawn = null;
    LinuxTitleBar.settings.value = const LinuxTitleBarSettings();
    maximized = false;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(const MethodChannel('window_manager'), null);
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

  for (final brightness in Brightness.values) {
    final name = brightness.name;
    final dark = brightness == Brightness.dark;

    testWidgets('layouts, $name', (tester) async {
      addTearDown(tester.view.reset);
      final rows = <(String, img.Image)>[];
      for (final layout in [
        ':minimize,maximize,close',
        'appmenu:close',
        'close,minimize,maximize:',
        'close:',
      ]) {
        for (final isMaximized in [false, true]) {
          maximized = isMaximized;
          LinuxTitleBar.settings.value = LinuxTitleBarSettings(
            layout: WindowControlLayout.parse(layout),
          );
          for (final width in [1000.0, 560.0]) {
            // A new tree, so the buttons read whether the window is maximized.
            await tester.pumpWidget(const SizedBox());
            await show(tester, brightness, Size(width, 160));
            expect(tester.takeException(), isNull, reason: '$layout $width');
            final start = find.byKey(const ValueKey('start window buttons'));
            if (start.evaluate().isNotEmpty) {
              final buttons = tester.getRect(start);
              final title = tester.getRect(find.byKey(const ValueKey('title')));
              final reason = '$layout $width';
              // In the window's corner, before the title.
              expect(buttons.top, 0, reason: reason);
              expect(
                buttons.right,
                lessThanOrEqualTo(title.left),
                reason: reason,
              );
              if (width > FluffyThemes.columnWidth * 2) {
                // Clear of the rail's tiles, which start below the bar, and
                // centred over the rail's column when they fit in it; wider,
                // they widen the corner cell from the window's edge.
                final rail = tester.getRect(find.byType(NaviRailItem).first);
                final controls = tester.getRect(
                  find.descendant(
                    of: start,
                    matching: find.byType(LinuxWindowControls),
                  ),
                );
                expect(
                  rail.top,
                  greaterThanOrEqualTo(buttons.bottom),
                  reason: reason,
                );
                expect(
                  controls.left + controls.right,
                  buttons.width + LinuxWindowControls.edgeInset <= rail.width
                      ? closeTo(rail.left + rail.right, 1)
                      : buttons.width + LinuxWindowControls.edgeInset,
                  reason: reason,
                );
              } else {
                expect(buttons.left, 0, reason: reason);
              }
            }
            rows.add((
              '"$layout"${isMaximized ? ' maximized' : ''}, ${width.round()} wide',
              await capture(tester, WindowsChrome.height + 64),
            ));
          }
        }
      }
      write('layouts_$name', sheet(rows, dark: dark));
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 11));
    });
  }
}
