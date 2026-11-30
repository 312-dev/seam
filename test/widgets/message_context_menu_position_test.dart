// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pages/chat/chat.dart';
import 'package:fluffychat/widgets/matrix.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../pages/chat_list/chat_list_fakes.dart';

class _Matrix extends FakeMatrix {
  _Matrix(super.fakeClient, super.prefs);

  @override
  bool get isMultiAccount => false;
}

/// Where the right-click menu of a message opens. In the two-pane layout the
/// chat sits in a nested navigator whose overlay starts right of the chat
/// list, while the menu is shown in the root overlay.
void main() {
  late FakeChatListClient client;
  const listWidth = 400.0;

  setUp(() async {
    client = await setUpFakeChatList('message context menu position');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMessageHandler(
      'dev.flutter.pigeon.wakelock_plus_platform_interface.WakelockPlusApi.toggle',
      (_) async => const StandardMessageCodec().encodeMessage(<Object?>[null]),
    );
    // Opening the chat disposes the audio players, which has no host here.
    messenger.setMockMethodCallHandler(
      const MethodChannel('com.ryanheise.just_audio.methods'),
      (call) async => <String, Object?>{},
    );
  });

  tearDown(() => tearDownFakeChatList(client));

  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 6; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)),
      );
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  /// Opens the chat, beside a chat list pane of [listWidth] when [twoPane].
  Future<void> open(WidgetTester tester, {required bool twoPane}) async {
    tester.view.physicalSize = twoPane
        ? const Size(1600, 900)
        : const Size(1200, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final room = addFakeChat(client, '!a:x', 'Alex', partner: '@alex:x');
    room.setMessages(['Right click me'], partner: '@alex:x');
    final prefs = await SharedPreferences.getInstance();
    final chat = ChatPage(roomId: room.id);
    final router = GoRouter(
      initialLocation: '/chat',
      routes: [
        GoRoute(
          path: '/chat',
          builder: (_, _) => twoPane
              ? Row(
                  children: [
                    const SizedBox(width: listWidth),
                    Expanded(
                      child: Navigator(
                        onGenerateRoute: (_) =>
                            MaterialPageRoute(builder: (_) => chat),
                      ),
                    ),
                  ],
                )
              : chat,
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

  /// Right-clicks the message and returns the cursor and the menu's bounds.
  Future<(Offset, Rect)> rightClick(WidgetTester tester) async {
    final cursor = tester.getCenter(find.text('Right click me'));
    await tester.tapAt(
      cursor,
      buttons: kSecondaryButton,
      kind: PointerDeviceKind.mouse,
    );
    await settle(tester);
    // The reaction row overflows by a few pixels in the test font.
    tester.takeException();
    final menu = find.byWidgetPredicate(
      (w) => w.runtimeType.toString() == '_PopupMenu<Object>',
    );
    expect(menu, findsOneWidget);
    return (cursor, tester.getRect(menu));
  }

  /// A menu too tall for the space below the cursor opens upwards, so the
  /// cursor is at its top or bottom edge.
  void expectAnchoredVertically(Offset cursor, Rect menu) {
    expect(
      [menu.top, menu.bottom].any((edge) => (edge - cursor.dy).abs() < 1),
      isTrue,
      reason: 'cursor ${cursor.dy} is not at the menu edge $menu',
    );
  }

  testWidgets('opens at the cursor beside a chat list pane', (tester) async {
    await open(tester, twoPane: true);
    final (cursor, menu) = await rightClick(tester);
    expect(cursor.dx, greaterThan(listWidth));
    expect(menu.left, closeTo(cursor.dx, 1));
    expectAnchoredVertically(cursor, menu);
  });

  testWidgets('opens at the cursor in a single pane', (tester) async {
    await open(tester, twoPane: false);
    final (cursor, menu) = await rightClick(tester);
    expect(menu.left, closeTo(cursor.dx, 1));
    expectAnchoredVertically(cursor, menu);
  });
}
