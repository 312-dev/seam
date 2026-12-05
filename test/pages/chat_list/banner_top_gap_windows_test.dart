// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

// ignore_for_file: depend_on_referenced_packages

import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pages/chat_list/chat_list.dart';
import 'package:fluffychat/pages/chat_list/navi_rail_item.dart';
import 'package:fluffychat/utils/release_notes/release_notes.dart';
import 'package:fluffychat/utils/release_notes/whats_new.dart';
import 'package:fluffychat/utils/windows_shell_ffi.dart';
import 'package:fluffychat/widgets/layouts/empty_page.dart';
import 'package:fluffychat/widgets/layouts/two_column_layout.dart';
import 'package:fluffychat/widgets/matrix.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'chat_list_fakes.dart';

/// On Windows the app draws its own title bar, which pads the top of the
/// app by its height, and in a wide window the chat list and the card
/// beside it share [TwoColumnLayout]'s scaffold, which shows a banner such
/// as What's new across the whole window. Below the banner the rail, the
/// list and the card start right away, as they start right below the bar
/// when no banner shows.
void main() {
  late FakeChatListClient client;

  setUp(() async {
    client = await setUpFakeChatList('banner top gap windows test');
    addFakeChat(client, '!grp:x', 'Squad Goals');
    addFakeChat(
      client,
      '!dm:x',
      'Harrison Young',
      partner: '@harrison:x',
      lastMessageTime: DateTime(2025),
    );
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('window_manager'),
          (call) async => call.method == 'isMaximized' ? false : null,
        );
  });

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(const MethodChannel('window_manager'), null);
    tearDownFakeChatList(client);
  });

  /// The app as Windows shows it in a wide window at 175 %: the title bar
  /// over the two columns, as the router builds them at `/rooms`.
  Future<void> pumpWindow(WidgetTester tester) async {
    tester.view.devicePixelRatio = 1.75;
    tester.view.physicalSize = const Size(2576, 1400);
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
          builder: (context, child) => WindowsChrome(
            showChatList: () => router.go('/rooms'),
            child: child!,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<void> showWhatsNew(WidgetTester tester) async {
    WhatsNew.showBanner(tester.element(find.byType(ChatList)), '2.13.0', [
      ReleaseNote(
        version: '2.13.0',
        date: DateTime(2026, 12),
        summary: 'Sharper profile pictures.',
        sections: const [],
      ),
    ]);
    await tester.pumpAndSettle();
  }

  /// Where the rail, the first chat and the card start.
  ({double rail, double chat, double card}) tops(WidgetTester tester) => (
    rail: tester.getRect(find.byType(NaviRailItem).first).top,
    chat: tester.getRect(find.text('Squad Goals').first).top,
    card: tester.getRect(find.byType(EmptyPage)).top,
  );

  testWidgets('below the banner nothing leaves room for the title bar', (
    tester,
  ) async {
    await pumpWindow(tester);
    final before = tops(tester);
    // Without a banner the card starts below the bar.
    expect(before.card, closeTo(WindowsChrome.height, 0.01));

    await showWhatsNew(tester);
    final banner = tester.getRect(
      find.byKey(const ValueKey('whats-new-banner')),
    );
    // Across the whole window from its top, its content below the bar.
    expect(banner.top, 0);
    expect(banner.width, closeTo(2576 / 1.75, 0.01));
    expect(banner.bottom, greaterThan(WindowsChrome.height));
    final below = banner.bottom;

    final shown = tops(tester);
    // The card starts right below the banner, and the rail and the list
    // move down by the banner's height less the bar it covers.
    expect(shown.card, closeTo(below, 0.01));
    expect(shown.rail - before.rail, closeTo(below, 0.01));
    expect(
      shown.chat - before.chat,
      closeTo(below - WindowsChrome.height, 0.01),
    );

    // Closed, everything is back where it was.
    await tester.tap(find.text('Close'));
    await tester.pumpAndSettle();
    final after = tops(tester);
    expect(after.card, closeTo(before.card, 0.01));
    expect(after.rail, closeTo(before.rail, 0.01));
    expect(after.chat, closeTo(before.chat, 0.01));

    await tester.pumpWidget(const SizedBox());
    await finishFakeChatList(tester, client);
  });
}
