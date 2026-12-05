// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pages/chat/chat.dart';
import 'package:fluffychat/pages/chat/events/liftable_bubble.dart';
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

/// Where a message's menu opens: around the message's own bubble, lined up
/// with it, and inside the chat's pane. In the two-pane layout the chat sits
/// in a nested navigator whose overlay starts right of the chat list, while
/// the menu covers the whole window from the root overlay.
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

  final menu = find.byKey(const ValueKey('message-menu'));
  final lifted = find.byKey(const ValueKey('message-menu-bubble'));
  final pill = find.byKey(const ValueKey('message-menu-pill'));
  final card = find.byKey(const ValueKey('message-menu-card'));

  /// Right-clicks the message and returns where its bubble was.
  Future<Rect> rightClick(WidgetTester tester) async {
    final message = find.text('Right click me', findRichText: true);
    final bubble = tester.getRect(
      find.ancestor(of: message, matching: find.byType(LiftableBubble)),
    );
    await tester.tapAt(
      tester.getCenter(message),
      buttons: kSecondaryButton,
      kind: PointerDeviceKind.mouse,
    );
    await settle(tester);
    expect(menu, findsOneWidget);
    return bubble;
  }

  /// The lifted bubble, the pill and the card all start at the bubble's
  /// left edge, the bubble at its own size and the card inside [pane].
  void expectAroundBubble(WidgetTester tester, Rect bubble, Rect pane) {
    final picture = tester.getRect(lifted);
    expect(picture.left, bubble.left);
    expect(picture.size, bubble.size);
    expect(tester.getRect(pill).left, bubble.left);
    expect(tester.getRect(card).left, bubble.left);
    expect(tester.getRect(pill).top, greaterThanOrEqualTo(pane.top + 8));
    expect(tester.getRect(card).bottom, lessThanOrEqualTo(pane.bottom - 8));
  }

  testWidgets('beside a chat list pane it stays in the chat\'s pane, its '
      'scrim over the whole window', (tester) async {
    await open(tester, twoPane: true);
    final bubble = await rightClick(tester);
    expect(bubble.left, greaterThan(listWidth));
    expectAroundBubble(
      tester,
      bubble,
      const Rect.fromLTRB(listWidth, 0, 1600, 900),
    );
    expect(tester.getRect(menu), Offset.zero & const Size(1600, 900));
  });

  testWidgets('in a single pane it lines up with the bubble', (tester) async {
    await open(tester, twoPane: false);
    final bubble = await rightClick(tester);
    expectAroundBubble(tester, bubble, Offset.zero & const Size(1200, 900));
  });
}
