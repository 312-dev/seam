// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

// ignore_for_file: depend_on_referenced_packages, deprecated_member_use

import 'package:fluffychat/config/themes.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/widgets/matrix.dart';
import 'package:fluffychat/widgets/presence_dot.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:matrix/matrix.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../pages/chat_list/chat_list_fakes.dart';
import '../utils/merged_contacts/fake_rooms.dart' show setMergedContacts;

class FakeChatMatrix extends FakeMatrix {
  FakeChatMatrix(super.fakeClient, super.prefs);

  @override
  bool get isMultiAccount => false;
}

/// Sam Example on iMessage and Xbox, linked as the contact `c_1`.
class OnlineStatusFixture {
  static const ghost = '@xbox_42:x';

  final FakeChatListClient client;
  late final FakeChatListRoom imessage;
  late final FakeChatListRoom xbox;

  OnlineStatusFixture._(this.client);

  static Future<OnlineStatusFixture> create({
    String name = 'Sam Example',
    bool spaces = true,
  }) async {
    final fixture = OnlineStatusFixture._(
      await setUpFakeChatList('online status widgets'),
    );
    fixture.imessage = fixture.addChat(
      '!imsg:x',
      name,
      '@imessage_tel=3a+15555550123:x',
      'iMessage',
    );
    fixture.xbox = fixture.addChat('!xbox:x', name, ghost, 'Xbox');
    if (spaces) {
      addFakeSpace(fixture.client, '!sp-im:x', 'iMessage', ['!imsg:x']);
      addFakeSpace(fixture.client, '!sp-xb:x', 'Xbox', ['!xbox:x']);
    }
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMessageHandler(
          'dev.flutter.pigeon.wakelock_plus_platform_interface.WakelockPlusApi.toggle',
          (_) async =>
              const StandardMessageCodec().encodeMessage(<Object?>[null]),
        );
    // No sounds: the plugin is not there to load them.
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('com.ryanheise.just_audio.methods'),
          (_) async => <String, Object?>{},
        );
    return fixture;
  }

  FakeChatListRoom addChat(
    String id,
    String name,
    String? ghost,
    String network,
  ) {
    final room = addFakeChat(client, id, name, partner: ghost);
    addFakeBridge(
      room,
      bot: '@${network.toLowerCase()}bot:x',
      network: network,
    );
    room.setMessages(const ['you on later?'], partner: ghost ?? '@someone:x');
    return room;
  }

  void link({
    String? onlineStatus,
    String sendVia = '!imsg:x',
    List<String> rooms = const ['!imsg:x', '!xbox:x'],
  }) => setMergedContacts(client, {
    'c_1': {
      'rooms': rooms,
      'send_via': sendVia,
      'updated': 1,
      'online_status': ?onlineStatus,
    },
  });

  /// What the server last said about [user].
  void setPresence(PresenceType type, {String? status, String user = ghost}) {
    final presence = CachedPresence(type, null, status, null, user);
    client.presences[user] = presence;
    client.onPresenceChanged.add(presence);
  }

  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 5; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  /// Shows [page] on a phone 411 wide in the app's dark theme. The page is
  /// pushed, as from the chat list.
  Future<void> show(WidgetTester tester, Widget page) async {
    tester.view.physicalSize = const Size(411 * 2, 800 * 2);
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);
    final prefs = await SharedPreferences.getInstance();
    final router = GoRouter(
      routes: [
        GoRoute(
          path: '/',
          builder: (_, _) => const Scaffold(body: Text('chat list')),
          routes: [
            GoRoute(path: 'page', builder: (_, _) => page),
            GoRoute(
              path: 'details',
              builder: (_, _) => const Scaffold(
                body: Center(
                  child: Hero(
                    tag: 'content_banner',
                    child: SizedBox.square(dimension: 120),
                  ),
                ),
              ),
            ),
          ],
        ),
      ],
    );
    await tester.pumpWidget(
      Provider<MatrixState>.value(
        value: FakeChatMatrix(client, prefs),
        child: MaterialApp.router(
          debugShowCheckedModeBanner: false,
          localizationsDelegates: L10n.localizationsDelegates,
          supportedLocales: L10n.supportedLocales,
          routerConfig: router,
          builder: (context, child) => Theme(
            data: FluffyThemes.buildTheme(context, Brightness.dark),
            child: child!,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    router.push('/page');
    await settle(tester);
    await settle(tester);
  }
}

/// The colour of the header's dot, or null when none is drawn.
Color? dotColor(WidgetTester tester) {
  final dot = find.descendant(
    of: find.byType(PresenceDot),
    matching: find.byType(AnimatedContainer),
  );
  if (dot.evaluate().isEmpty) return null;
  return (tester.widget<AnimatedContainer>(dot).decoration as BoxDecoration)
      .color;
}
