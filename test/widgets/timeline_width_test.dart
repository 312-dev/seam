// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

// ignore_for_file: depend_on_referenced_packages

import 'package:fluffychat/config/setting_keys.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pages/chat/chat.dart';
import 'package:fluffychat/pages/chat/chat_input_row.dart';
import 'package:fluffychat/pages/chat/typing_indicators.dart';
import 'package:fluffychat/utils/platform_infos.dart';
import 'package:fluffychat/widgets/layouts/two_column_layout.dart';
import 'package:fluffychat/widgets/matrix.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:matrix/matrix.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../pages/chat_list/chat_list_fakes.dart';

class _Matrix extends FakeMatrix {
  _Matrix(super.fakeClient, super.prefs);

  @override
  bool get isMultiAccount => false;
}

/// The chat spans its whole pane however wide: someone else's messages and
/// the typing bubble keep to the left edge, the user's own to the right,
/// each at the inset a narrower chat has, and the composer spans the pane
/// less its margin.
void main() {
  late FakeChatListClient client;
  var run = 0;

  setUp(() async {
    PlatformInfos.debugOperatingSystem = 'windows';
    client = await setUpFakeChatList('timeline width');
    run++;
    // Typing would tell the (fake) server.
    await AppSettings.sendTypingNotifications.setItem(false);
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMessageHandler(
          'dev.flutter.pigeon.wakelock_plus_platform_interface.WakelockPlusApi.toggle',
          (_) async =>
              const StandardMessageCodec().encodeMessage(<Object?>[null]),
        );
  });

  tearDown(() async {
    PlatformInfos.debugOperatingSystem = null;
    await AppSettings.sendTypingNotifications.setItem(true);
    await AppSettings.store.remove(AppSettings.chatListWidth.key);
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

  /// The group open in the main window [window] wide, the chat list
  /// [listWidth] wide beside it, Sam typing.
  Future<void> open(
    WidgetTester tester, {
    required double window,
    required double listWidth,
  }) async {
    tester.view.physicalSize = Size(window, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await AppSettings.chatListWidth.setItem(listWidth);
    final room = addFakeChat(client, '!grp$run:x', 'Squad Goals');
    room.setMessages([
      'Pizza or tacos?',
      'Tacos, obviously',
    ], partner: '@sam:x');
    room.ephemerals['m.typing'] = BasicEvent(
      type: 'm.typing',
      content: {
        'user_ids': ['@sam:x'],
      },
    );
    final prefs = await SharedPreferences.getInstance();
    final router = GoRouter(
      routes: [
        GoRoute(
          path: '/',
          builder: (_, _) => TwoColumnLayout(
            mainView: const SizedBox.expand(),
            sideView: ChatPage(roomId: room.id),
          ),
        ),
      ],
    );
    await tester.pumpWidget(
      Provider<MatrixState>.value(
        value: _Matrix(client, prefs),
        child: MaterialApp.router(
          localizationsDelegates: L10n.localizationsDelegates,
          supportedLocales: L10n.supportedLocales,
          routerConfig: router,
        ),
      ),
    );
    await settle(tester);
  }

  /// The chat card.
  Rect card(WidgetTester tester) => tester.getRect(
    find
        .ancestor(
          of: find.byType(ChatPageWithRoom),
          matching: find.byType(ClipRRect),
        )
        .first,
  );

  Rect textOf(WidgetTester tester, String text) => tester.getRect(
    find.byWidgetPredicate(
      (w) => w is RichText && w.text.toPlainText() == text,
    ),
  );

  /// How far in from the card's edges everything sits: someone else's
  /// message and the typing bubble from the left, the user's own message
  /// from the right, and the composer's pill from both.
  ({
    double theirs,
    double typing,
    double mine,
    double pillLeft,
    double pillRight,
  })
  insets(WidgetTester tester) {
    final pane = card(tester);
    final pill = tester.getRect(
      find
          .descendant(
            of: find.byType(ChatComposer),
            matching: find.byType(Material),
          )
          .first,
    );
    return (
      theirs: textOf(tester, 'Pizza or tacos?').left - pane.left,
      typing:
          tester
              .getRect(
                find.descendant(
                  of: find.byType(TypingIndicators),
                  matching: find.byKey(const ValueKey('typing-avatars')),
                ),
              )
              .left -
          pane.left,
      mine: pane.right - textOf(tester, 'Tacos, obviously').right,
      pillLeft: pill.left - pane.left,
      pillRight: pane.right - pill.right,
    );
  }

  testWidgets('a chat card 1800 wide puts everything where a 652 wide one '
      'does', (tester) async {
    // 1300 - 80 - 560 - 8: narrower than any cap.
    await open(tester, window: 1300, listWidth: 560);
    expect(card(tester).width, 652);
    final narrow = insets(tester);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 11));

    // 2268 - 80 - 380 - 8.
    await open(tester, window: 2268, listWidth: 380);
    expect(card(tester).width, 1800);
    final wide = insets(tester);
    expect(wide.theirs, narrow.theirs, reason: 'someone else\'s message');
    expect(wide.typing, narrow.typing, reason: 'the typing bubble');
    expect(wide.mine, narrow.mine, reason: 'my own message');
    expect(wide.pillLeft, narrow.pillLeft, reason: 'the composer, left');
    expect(wide.pillRight, narrow.pillRight, reason: 'the composer, right');
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 11));
  });

  testWidgets('the composer spans the card less its margin', (tester) async {
    await open(tester, window: 2268, listWidth: 380);
    final pane = card(tester);
    final row = tester.getRect(find.byType(ChatInputRow));
    // Less a margin on each side, nothing caps it.
    expect(row.width, greaterThan(pane.width - 100));
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 11));
  });
}
