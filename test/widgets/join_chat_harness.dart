// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

// ignore_for_file: depend_on_referenced_packages, deprecated_member_use

import 'package:fluffychat/config/themes.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pages/chat/chat.dart';
import 'package:fluffychat/utils/merged_contacts/store.dart';
import 'package:fluffychat/widgets/matrix.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:matrix/matrix.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../pages/chat_list/chat_list_fakes.dart';
import 'online_status_harness.dart' show FakeChatMatrix;

/// An account with Nick's chat open and others to join to it, each chat in
/// its network's space.
class JoinFixture {
  final FakeChatListClient client;
  late final FakeChatListRoom nick;
  late final FakeChatListRoom wolf;
  late final FakeChatListRoom mia;

  JoinFixture._(this.client);

  static Future<JoinFixture> create() async {
    final fixture = JoinFixture._(await setUpFakeChatList('join chat widgets'));
    for (final (id, name) in const [
      ('!sp-im:x', 'iMessage'),
      ('!sp-gm:x', 'Google Messages'),
      ('!sp-xb:x', 'Xbox'),
    ]) {
      addFakeSpace(fixture.client, id, name, const []);
    }
    fixture.nick = fixture.add(
      '!nick:x',
      'Nick Andrist',
      'iMessage',
      partner: '@imessage_tel=3a+14045550101:x',
    );
    fixture.wolf = fixture.add(
      '!wolf:x',
      'ShadowWolf88',
      'Xbox',
      partner: '@xbox_1:x',
    );
    fixture.mia = fixture.add(
      '!mia:x',
      'Mia Shadow',
      'iMessage',
      partner: '@imessage_mailto=3amia=40x.org:x',
    );
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMessageHandler(
      'dev.flutter.pigeon.wakelock_plus_platform_interface.WakelockPlusApi.toggle',
      (_) async => const StandardMessageCodec().encodeMessage(<Object?>[null]),
    );
    // No sounds: the plugin is not there to load them.
    messenger.setMockMethodCallHandler(
      const MethodChannel('com.ryanheise.just_audio.methods'),
      (_) async => <String, Object?>{},
    );
    return fixture;
  }

  MergedContactsStore get store => MergedContactsStore.forClient(client);

  FakeChatListRoom add(
    String id,
    String name,
    String network, {
    String? partner,
  }) {
    final room = addFakeChat(client, id, name, partner: partner);
    addFakeBridge(
      room,
      bot: '@${network.toLowerCase().split(' ').first}bot:x',
      network: network,
    );
    room.setMessages(const ['hey'], partner: partner ?? '@someone:x');
    _file(id, network);
    return room;
  }

  /// A group with [people] (user ID to display name) on [network], as
  /// [addFakeBridgedGroup] makes one, in the network's space.
  FakeChatListRoom addBridgedGroup(
    String id,
    String network,
    Map<String, String> people, {
    String? name,
    bool groupDm = false,
    bool listed = false,
  }) {
    final room = addFakeBridgedGroup(
      client,
      id,
      people: people,
      name: name,
      bot: '@${network.toLowerCase().split(' ').first}bot:x',
      network: network,
      groupDm: groupDm,
      listed: listed,
    );
    _file(id, network);
    return room;
  }

  static const drewIm = '@imessage_tel=3a+14045550142:x';
  // Nick's iMessage ghost, as in his chat.
  static const nickIm = '@imessage_tel=3a+14045550101:x';
  static const drewXbox = '@xbox_2535400000000001:x';
  static const yelowXbox = '@xbox_2535400000000002:x';
  static const xboxPeople = {
    drewXbox: 'Drewster2461',
    yelowXbox: 'yelowjackets',
    '@xbox_2535400000000003:x': 'runnerkid777',
  };

  /// Grayson's chats as they are: Squad Goals on iMessage with Drew and
  /// Nick, his chat with Drew there, and on Xbox the group with
  /// Drewster2461, yelowjackets and runnerkid777 (`!xg:x`, and with [twice]
  /// `!xg2:x` too, as the bridge made two) beside one-to-one chats with the
  /// first two. With [linked] Drew's two one-to-one chats are merged, so
  /// Drewster2461 is known to be him. The store is made anew afterwards, as
  /// when the app starts, so it finds the same-people groups.
  Future<void> squadAndXbox({
    bool listed = false,
    bool twice = false,
    bool linked = false,
  }) async {
    addBridgedGroup('!squad:x', 'iMessage', {
      drewIm: 'Drew Andersen',
      nickIm: 'Nick Andrist',
    }, name: 'Squad Goals');
    add('!drewim:x', 'Drew Andersen', 'iMessage', partner: drewIm);
    add('!drew:x', 'Drewster2461', 'Xbox', partner: drewXbox);
    add('!yelow:x', 'yelowjackets', 'Xbox', partner: yelowXbox);
    addXboxGroupDm('!xg:x', xboxPeople, listed: listed);
    if (twice) addXboxGroupDm('!xg2:x', xboxPeople);
    if (linked) await store.merge(['!drewim:x', '!drew:x']);
    MergedContactsStore.disposeFor(client);
    await store.loaded;
  }

  /// An Xbox group DM with [people] (see [addBridgedGroup]).
  FakeChatListRoom addXboxGroupDm(
    String id,
    Map<String, String> people, {
    bool listed = false,
  }) => addBridgedGroup(id, 'Xbox', people, groupDm: true, listed: listed);

  void _file(String id, String network) => client.rooms
      .firstWhere((space) => space.isSpace && space.name == network)
      .setState(
        StrippedStateEvent(
          type: EventTypes.SpaceChild,
          content: {
            'via': ['x'],
          },
          senderId: '@bridge:x',
          stateKey: id,
        ),
      );

  /// A chat of Nick's on Google Messages, with the same number.
  FakeChatListRoom addNicksSms() => add(
    '!sms:x',
    'Nick Andrist',
    'Google Messages',
    partner: '@gmessages_tel=3a+14045550101:x',
  );

  late GoRouter router;

  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 5; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  /// Opens [room]'s chat in the app's dark theme, its routes as in the app.
  Future<void> open(
    WidgetTester tester, {
    String room = '!nick:x',
    Size size = const Size(390, 844),
    Key? boundary,
  }) async {
    tester.view.physicalSize = size * 2;
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);
    final prefs = await SharedPreferences.getInstance();
    router = GoRouter(
      initialLocation: '/rooms',
      routes: [
        GoRoute(
          path: '/rooms',
          builder: (_, _) => const Scaffold(body: Text('chat list')),
          routes: [
            GoRoute(
              path: 'contact/:id',
              builder: (_, state) =>
                  ChatPage(roomId: '', contactId: state.pathParameters['id']),
            ),
            GoRoute(
              path: ':id',
              builder: (_, state) =>
                  ChatPage(roomId: state.pathParameters['id']!),
            ),
          ],
        ),
      ],
    );
    await tester.pumpWidget(
      RepaintBoundary(
        key: boundary,
        child: Provider<MatrixState>.value(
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
      ),
    );
    await tester.pumpAndSettle();
    router.push(
      store.contactForRoom(room) == null
          ? '/rooms/$room'
          : '/rooms/contact/${store.contactForRoom(room)!.id}',
    );
    await settle(tester);
    await settle(tester);
  }

  /// Opens the app bar's network menu and picks "Add network".
  Future<void> tapPlus(WidgetTester tester) async {
    await tester.tap(
      find.byKey(const ValueKey('network-menu-button')).hitTestable(),
    );
    await settle(tester);
    await tester.tap(find.text('Add network').hitTestable());
    await settle(tester);
  }

  Future<void> search(WidgetTester tester, String text) async {
    await tester.enterText(find.byType(SearchBar), text);
    await settle(tester);
  }

  Future<void> tapText(WidgetTester tester, String text) async {
    await tester.tap(find.text(text).hitTestable());
    await settle(tester);
    // The wait before looking for merge suggestions after a change.
    await tester.pump(const Duration(seconds: 4));
  }
}
