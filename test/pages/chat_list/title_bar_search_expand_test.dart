// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

// ignore_for_file: depend_on_referenced_packages

import 'dart:io';

import 'package:fluffychat/config/themes.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pages/chat_list/chat_filter_menu.dart';
import 'package:fluffychat/pages/chat_list/chat_list.dart';
import 'package:fluffychat/pages/chat_list/title_bar_search.dart';
import 'package:fluffychat/utils/windows_shell_ffi.dart';
import 'package:fluffychat/widgets/matrix.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'chat_list_fakes.dart';

/// The Windows title bar's search in windows of any width: the pill
/// narrows with the window down to a round button and never overflows or
/// goes away, and a pill too narrow for its hint opens into a field across
/// the bar.
void main() {
  late FakeChatListClient client;

  // The app's font, so the title takes the room it takes in the app.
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
  });

  setUp(() async {
    client = await setUpFakeChatList('title bar search expand test');
    addFakeChat(client, '!grp:x', 'Squad Goals');
    addFakeChat(
      client,
      '!dm:x',
      'Harrison Young',
      partner: '@harrison:x',
      lastMessageTime: DateTime(2025),
    );
    // Maximized, so the chrome does not measure the window against the
    // monitor, which needs more of the platform than these tests give.
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('window_manager'),
          (call) async => call.method == 'isMaximized' ? true : null,
        );
  });

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(const MethodChannel('window_manager'), null);
    tearDownFakeChatList(client);
  });

  /// The app as Windows shows it in a window [width] wide, the chat list
  /// under the title bar; with animations off when [noAnimations].
  Future<void> pumpWindow(
    WidgetTester tester,
    double width, {
    bool noAnimations = false,
  }) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = Size(width, 600);
    addTearDown(tester.view.reset);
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
      Provider<MatrixState>.value(
        value: FakeMatrix(client, prefs),
        child: MaterialApp.router(
          localizationsDelegates: L10n.localizationsDelegates,
          supportedLocales: L10n.supportedLocales,
          routerConfig: router,
          builder: (context, child) {
            final chrome = Theme(
              data: FluffyThemes.buildTheme(context, Brightness.light),
              child: WindowsChrome(
                showChatList: () => router.go('/rooms'),
                child: child!,
              ),
            );
            if (!noAnimations) return chrome;
            return MediaQuery(
              data: MediaQuery.of(context).copyWith(disableAnimations: true),
              child: chrome,
            );
          },
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<void> finish(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    await finishFakeChatList(tester, client);
  }

  Finder field() => find.byType(TitleBarSearchField);

  Finder textField() =>
      find.descendant(of: field(), matching: find.byType(TextField));

  Finder close() =>
      find.descendant(of: field(), matching: find.byTooltip('Cancel'));

  Finder title() => find.descendant(
    of: find.byType(ChatFilterButton),
    matching: find.text('Chats'),
  );

  /// How much of the title shows, 0 to 1.
  double titleOpacity(WidgetTester tester) => tester
      .widgetList<Opacity>(
        find.ancestor(of: title(), matching: find.byType(Opacity)),
      )
      .fold(1.0, (opacity, widget) => opacity * widget.opacity);

  /// How much of [text] shows in the field, 0 to 1.
  double opacityOf(WidgetTester tester, Finder text) => tester
      .widgetList<Opacity>(
        find.ancestor(of: text, matching: find.byType(Opacity)),
      )
      .fold(1.0, (opacity, widget) => opacity * widget.opacity);

  /// How much of the hint shows in the field, 0 to 1: the most of any text
  /// reading "Search" in it, the text field's own hint or another.
  double hintOpacity(WidgetTester tester) {
    final hints = find.descendant(of: field(), matching: find.text('Search'));
    return hints
        .evaluate()
        .map((element) => opacityOf(tester, find.byWidget(element.widget)))
        .fold(0.0, (most, opacity) => opacity > most ? opacity : most);
  }

  ChatListController list(WidgetTester tester) =>
      tester.state<ChatListController>(find.byType(ChatList));

  TitleBarSearch search(WidgetTester tester) => list(tester).titleBarSearch!;

  Rect account(WidgetTester tester) =>
      tester.getRect(find.byKey(const Key('accounts_and_settings_buttons')));

  group('the pill in windows of any width', () {
    test('520 wide down to a 900 wide window, then narrower with it, and '
        'never under a 32 round button', () {
      for (final (window, pill) in [
        (2560.0, 520.0),
        (1180.0, 520.0),
        (1179.0, 520.0),
        (900.0, 520.0),
        (800.0, 420.0),
        (600.0, 220.0),
        (424.0, 44.0),
        (412.0, 32.0),
        (400.0, 32.0),
        (300.0, 32.0),
      ]) {
        expect(WindowsChrome.searchWidth(window), pill, reason: 'at $window');
      }
    });

    test('beside the rail, which the bar starts after, 520 wide from a 980 '
        'wide window', () {
      for (final (window, pill) in [
        (1280.0, 520.0),
        (980.0, 520.0),
        (900.0, 440.0),
        (840.0, 380.0),
      ]) {
        expect(
          WindowsChrome.searchWidth(window, barLeft: 80),
          pill,
          reason: 'at $window',
        );
      }
    });

    test('centred, but never closer than 16 to the account button', () {
      for (var window = 300.0; window <= 2560; window += 2) {
        final pill = WindowsChrome.searchWidth(window);
        final left = WindowsChrome.searchLeft(window);
        expect(left + pill, lessThanOrEqualTo(window - 146 - 28 - 16));
        if (window >= 412) expect(left, (window - pill) / 2);
      }
    });

    for (final width in [
      1280.0,
      1180.0,
      1000.0,
      900.0,
      860.0,
      740.0,
      640.0,
      560.0,
      540.0,
      520.0,
      500.0,
      480.0,
      470.0,
      460.0,
      424.0,
      412.0,
      400.0,
      380.0,
    ]) {
      testWidgets('$width wide: in place, and no overflow at rest or with '
          'text', (tester) async {
        await pumpWindow(tester, width);
        expect(tester.takeException(), isNull);
        // Two columns from 840 wide, the rail running up beside the bar.
        final rail = width >= 840 ? 80.0 : 0.0;
        final pill = tester.getRect(field());
        expect(pill.width, WindowsChrome.searchWidth(width, barLeft: rail));
        expect(pill.left, WindowsChrome.searchLeft(width, barLeft: rail));
        // The title shows in full, not cut short.
        expect(
          tester.renderObject<RenderParagraph>(title()).didExceedMaxLines,
          isFalse,
        );
        expect(pill.height, 32);
        expect(pill.right, lessThanOrEqualTo(account(tester).left - 16));

        search(tester).focus();
        await tester.pumpAndSettle();
        await tester.enterText(textField(), 'squad');
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        expect(find.text('Harrison Young'), findsNothing);
        await finish(tester);
      });
    }

    testWidgets('the hints fade out as the pill narrows, before they would '
        'be cut off', (tester) async {
      for (final (width, shortcut, hint) in [
        (1280.0, 1.0, 1.0),
        (860.0, 1.0, 1.0),
        (700.0, 1 / 3, 1.0),
        (660.0, 0.0, 1.0),
        (496.0, 0.0, 0.5),
        (470.0, 0.0, 0.0),
      ]) {
        await pumpWindow(tester, width);
        final ctrlK = find.descendant(
          of: field(),
          matching: find.text('Ctrl+K'),
        );
        expect(
          ctrlK.evaluate().isEmpty ? 0.0 : opacityOf(tester, ctrlK),
          closeTo(shortcut, 0.01),
          reason: 'Ctrl+K at $width',
        );
        expect(
          hintOpacity(tester),
          closeTo(hint, 0.01),
          reason: 'the hint at $width',
        );
        await finish(tester);
      }
    });
  });

  group('a pill too narrow for its hint opens into a field', () {
    // 424 wide, as Grayson's window: a 44 wide pill at 190.
    const width = 424.0;
    const rest = Rect.fromLTWH(190, 8, 44, 32);
    const open = Rect.fromLTRB(16, 8, 234, 40);

    testWidgets('a click grows it to the start of the bar in 400 ms; Escape '
        'folds it back in 250 ms', (tester) async {
      await pumpWindow(tester, width);
      final accountAtRest = account(tester);
      expect(tester.getRect(field()), rest);
      expect(close(), findsNothing);
      expect(titleOpacity(tester), 1);

      await tester.tap(field());
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));
      final midway = tester.getRect(field());
      expect(midway.left, inExclusiveRange(open.left, rest.left));
      expect(midway.right, rest.right);
      expect(titleOpacity(tester), 0, reason: 'gone in the first 30%');
      await tester.pump(const Duration(milliseconds: 200));
      expect(tester.getRect(field()), open);
      expect(search(tester).focusNode.hasFocus, isTrue);
      // The search icon has turned into the close button, at the end of
      // the field, and the account button stays where it was.
      expect(close(), findsOneWidget);
      expect(tester.getCenter(close()), Offset(open.right - 16, 24));
      expect(account(tester), accountAtRest);

      // Typing searches the list as it does in a wide window.
      await tester.enterText(textField(), 'squad');
      await tester.pumpAndSettle();
      expect(list(tester).isSearchMode, isTrue);
      expect(find.text('Harrison Young'), findsNothing);

      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));
      expect(tester.getRect(field()), rest);
      expect(titleOpacity(tester), 1);
      expect(close(), findsNothing);
      expect(list(tester).isSearchMode, isFalse);
      expect(search(tester).textController.text, isEmpty);
      expect(find.text('Harrison Young'), findsOneWidget);
      await finish(tester);
    });

    testWidgets('Ctrl+K opens it, and the close button folds it back', (
      tester,
    ) async {
      await pumpWindow(tester, width);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyK);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await tester.pumpAndSettle();
      expect(tester.getRect(field()), open);
      expect(search(tester).focusNode.hasFocus, isTrue);

      await tester.tap(close());
      await tester.pumpAndSettle();
      expect(tester.getRect(field()), rest);
      expect(search(tester).focusNode.hasFocus, isFalse);
      await finish(tester);
    });

    testWidgets('a click elsewhere before anything is typed folds it back', (
      tester,
    ) async {
      await pumpWindow(tester, width);
      await tester.tap(field());
      await tester.pumpAndSettle();
      expect(tester.getRect(field()), open);

      search(tester).focusNode.unfocus();
      await tester.pumpAndSettle();
      expect(tester.getRect(field()), rest);
      await finish(tester);
    });

    testWidgets('with animations off it opens and closes at once', (
      tester,
    ) async {
      await pumpWindow(tester, width, noAnimations: true);
      await tester.tap(field());
      await tester.pump();
      expect(tester.getRect(field()), open);
      expect(titleOpacity(tester), 0);

      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pump();
      expect(tester.getRect(field()), rest);
      expect(titleOpacity(tester), 1);
      await finish(tester);
    });

    testWidgets('a pill with room for its hint takes the cursor in place', (
      tester,
    ) async {
      await pumpWindow(tester, 640);
      final rect = tester.getRect(field());
      await tester.tap(field());
      await tester.pumpAndSettle();
      expect(search(tester).focusNode.hasFocus, isTrue);
      expect(tester.getRect(field()), rect);
      expect(titleOpacity(tester), 1);
      await finish(tester);
    });
  });
}
