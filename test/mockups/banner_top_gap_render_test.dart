// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

// ignore_for_file: depend_on_referenced_packages

// Renders the chat list in the dark theme with What's new showing, on a
// Pixel 10 to build/banner_top_gap/<STAGE>.png and in a wide Windows
// window at 175 %, title bar and both columns, to <STAGE>_windows.png,
// STAGE (before or after) naming the code being rendered. Asserts nothing;
// the layout itself is checked in test/pages/chat_list/banner_top_gap_test.dart
// and banner_top_gap_windows_test.dart.

import 'dart:io';
import 'dart:ui' as ui;

import 'package:fluffychat/config/themes.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pages/chat_list/chat_list.dart';
import 'package:fluffychat/utils/release_notes/release_notes.dart';
import 'package:fluffychat/utils/release_notes/whats_new.dart';
import 'package:fluffychat/utils/windows_shell_ffi.dart';
import 'package:fluffychat/widgets/layouts/empty_page.dart';
import 'package:fluffychat/widgets/layouts/two_column_layout.dart';
import 'package:fluffychat/widgets/matrix.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../pages/chat_list/chat_list_fakes.dart';

const _out = 'build/banner_top_gap';
const _stage = String.fromEnvironment('STAGE', defaultValue: 'after');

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
    client = await setUpFakeChatList('banner top gap render');
    addFakeChat(client, '!grp:x', 'Squad Goals');
    addFakeChat(
      client,
      '!dm:x',
      'Payton Adams',
      partner: '@payton:x',
      lastMessageTime: DateTime(2025),
    );
  });

  tearDown(() => tearDownFakeChatList(client));

  final note = ReleaseNote(
    version: '2.13.0',
    date: DateTime(2026, 12),
    summary:
        'Pick photos right in the chat, choose which address you send '
        'from, and see sharper profile pictures.',
    sections: const [],
  );

  /// Writes what is on screen, at [dpr], to [name] under [_out]: the
  /// boundary keyed `shot` where there is one, else the outermost one
  /// around the chat list.
  Future<void> capture(WidgetTester tester, double dpr, String name) async {
    final shot = find.byKey(const ValueKey('shot'));
    final boundary = tester.renderObject<RenderRepaintBoundary>(
      shot.evaluate().isNotEmpty
          ? shot
          : find
                .ancestor(
                  of: find.byType(ChatList),
                  matching: find.byType(RepaintBoundary),
                )
                .last,
    );
    await tester.runAsync(() async {
      final image = await boundary.toImage(pixelRatio: dpr);
      final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
      image.dispose();
      Directory(_out).createSync(recursive: true);
      File('$_out/$name.png').writeAsBytesSync(bytes!.buffer.asUint8List());
    });
  }

  testWidgets('render', (tester) async {
    const dpr = 2.625;
    tester.view.devicePixelRatio = dpr;
    tester.view.physicalSize = const Size(1080, 2410);
    tester.view.padding = const FakeViewPadding(top: 170);
    addTearDown(tester.view.reset);
    await pumpFakeChatList(tester, client, brightness: Brightness.dark);
    WhatsNew.showBanner(tester.element(find.byType(ChatList)), '2.13.0', [
      note,
    ]);
    await tester.pumpAndSettle();
    await capture(tester, dpr, _stage);

    await finishFakeChatList(tester, client);
  });

  testWidgets('render windows', (tester) async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('window_manager'),
          (call) async => call.method == 'isMaximized' ? false : null,
        );
    addTearDown(
      () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(
            const MethodChannel('window_manager'),
            null,
          ),
    );
    // The size of the screenshot the gap was reported in, at 175 %.
    const dpr = 1.75;
    tester.view.devicePixelRatio = dpr;
    tester.view.physicalSize = const Size(2576, 884);
    addTearDown(tester.view.reset);
    final prefs = await SharedPreferences.getInstance();
    final router = GoRouter(
      initialLocation: '/rooms',
      routes: [
        GoRoute(
          path: '/rooms',
          builder: (context, state) => const TwoColumnLayout(
            mainView: ChatList(activeChat: null),
            sideView: EmptyPage(),
          ),
        ),
      ],
    );
    await tester.pumpWidget(
      Provider<MatrixState>.value(
        value: FakeMatrix(client, prefs),
        child: MaterialApp.router(
          theme: ThemeData(
            appBarTheme: const AppBarTheme(
              systemOverlayStyle: SystemUiOverlayStyle.dark,
            ),
          ),
          localizationsDelegates: L10n.localizationsDelegates,
          supportedLocales: L10n.supportedLocales,
          routerConfig: router,
          // Keyed to capture the title bar with the app below it.
          builder: (context, child) => RepaintBoundary(
            key: const ValueKey('shot'),
            child: Theme(
              data: FluffyThemes.buildTheme(context, Brightness.dark),
              child: WindowsChrome(
                showChatList: () => router.go('/rooms'),
                child: child!,
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    WhatsNew.showBanner(tester.element(find.byType(ChatList)), '2.13.0', [
      note,
    ]);
    await tester.pumpAndSettle();
    await capture(tester, dpr, '${_stage}_windows');

    await tester.pumpWidget(const SizedBox());
    await finishFakeChatList(tester, client);
  });
}
