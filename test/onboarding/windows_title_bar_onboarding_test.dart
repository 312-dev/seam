// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

// ignore_for_file: depend_on_referenced_packages

import 'dart:ui' as ui;

import 'package:fluffychat/config/routes.dart';
import 'package:fluffychat/config/themes.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pages/chat_list/title_bar_search.dart';
import 'package:fluffychat/pages/intro/intro_page.dart';
import 'package:fluffychat/utils/platform_infos.dart';
import 'package:fluffychat/utils/windows_shell_ffi.dart';
import 'package:fluffychat/widgets/matrix.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:matrix/matrix.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../pages/chat_list/chat_list_fakes.dart';

/// A client whose sign-in the test switches.
class _Client extends FakeChatListClient {
  _Client(super.clientName, {required super.database});

  bool loggedIn = false;

  @override
  bool isLogged() => loggedIn;
}

class _Matrix extends FakeMatrix {
  _Matrix(super.fakeClient, super.prefs);

  @override
  bool get isMultiAccount => false;

  @override
  Matrix get widget => Matrix(clients: [fakeClient], store: prefs);
}

/// The Windows title bar over the sign-in steps, whose background runs up
/// under it: no dark band, only the window buttons, readable on the page.
void main() {
  late _Client client;

  setUp(() async {
    client = await setUpFakeChatList<_Client>(
      'title bar onboarding',
      create: (name, database) => _Client(name, database: database),
    );
    PlatformInfos.debugOperatingSystem = 'windows';
    IntroPage.morphed = true;
    // Maximized, so the chrome does not measure the window against the
    // monitor, which needs more of the platform than these tests give.
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('window_manager'),
          (call) async => call.method == 'isMaximized' ? true : null,
        );
  });

  tearDown(() {
    PlatformInfos.debugOperatingSystem = null;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(const MethodChannel('window_manager'), null);
    tearDownFakeChatList(client);
  });

  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 10; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  Future<GoRouter> pumpApp(
    WidgetTester tester,
    Brightness brightness,
    String location,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1280, 720);
    addTearDown(tester.view.reset);
    final prefs = await SharedPreferences.getInstance();
    final router = GoRouter(
      initialLocation: location,
      routes: [
        ...AppRoutes.routes,
        GoRoute(
          path: '/plain',
          builder: (context, state) =>
              const Scaffold(body: Text('a page of its own')),
        ),
      ],
    );
    await tester.pumpWidget(
      RepaintBoundary(
        key: const ValueKey('shot'),
        child: Provider<MatrixState>.value(
          value: _Matrix(client, prefs),
          child: MaterialApp.router(
            localizationsDelegates: L10n.localizationsDelegates,
            supportedLocales: L10n.supportedLocales,
            routerConfig: router,
            builder: (context, child) => Theme(
              data: FluffyThemes.buildTheme(context, brightness),
              child: WindowsChrome(
                showChatList: () => router.go('/rooms'),
                child: child!,
              ),
            ),
          ),
        ),
      ),
    );
    await settle(tester);
    return router;
  }

  /// The colour at [at] in the window.
  Future<Color> pixel(WidgetTester tester, Offset at) async {
    final boundary = tester.renderObject<RenderRepaintBoundary>(
      find.byKey(const ValueKey('shot')),
    );
    return (await tester.runAsync(() async {
      final image = await boundary.toImage();
      final data = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
      final i = (at.dy.round() * image.width + at.dx.round()) * 4;
      image.dispose();
      return Color.fromARGB(
        255,
        data!.getUint8(i),
        data.getUint8(i + 1),
        data.getUint8(i + 2),
      );
    }))!;
  }

  /// The colours the window buttons draw their glyphs in.
  Iterable<Color> glyphColors(WidgetTester tester) => tester
      .widgetList<CustomPaint>(
        find.byWidgetPredicate(
          (widget) =>
              widget is CustomPaint &&
              widget.painter.runtimeType.toString() == '_CaptionGlyphPainter',
        ),
      )
      .map((paint) => (paint.painter as dynamic).color as Color);

  for (final brightness in Brightness.values) {
    testWidgets('${brightness.name}: the welcome page runs up under the bar, '
        'which holds only the window buttons', (tester) async {
      await pumpApp(tester, brightness, '/home');
      expect(find.byType(IntroPage), findsOneWidget);
      // The page's cobalt in the band, not the app's surface.
      final band = await pixel(tester, const Offset(640, 24));
      final below = await pixel(tester, const Offset(640, 60));
      expect(
        (band.b * 255 - below.b * 255).abs(),
        lessThan(12),
        reason: 'the band shows the page: $band, below it $below',
      );
      expect(find.byType(TitleBarSearchField), findsNothing);
      expect(
        find.byKey(const Key('accounts_and_settings_buttons')),
        findsNothing,
      );
      // Light glyphs on the dark page, in either theme.
      expect(glyphColors(tester), hasLength(3));
      for (final color in glyphColors(tester)) {
        expect(color.computeLuminance(), greaterThan(0.5));
      }
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 2));
    });
  }

  testWidgets('signing out takes the search and account button off the bar', (
    tester,
  ) async {
    client.loggedIn = true;
    final router = await pumpApp(tester, Brightness.light, '/plain');
    expect(find.byType(TitleBarSearchField), findsOneWidget);

    // As Matrix does on a sign out: the client says so and the app goes
    // to the start, here a page that is not one of the sign-in steps.
    client.loggedIn = false;
    client.onLoginStateChanged.add(LoginState.loggedOut);
    router.go('/plain?again');
    await settle(tester);
    expect(find.byType(TitleBarSearchField), findsNothing);
    expect(
      find.byKey(const Key('accounts_and_settings_buttons')),
      findsNothing,
    );
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 2));
  });
}
