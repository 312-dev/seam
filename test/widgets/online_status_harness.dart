// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

// ignore_for_file: depend_on_referenced_packages, deprecated_member_use

import 'dart:io';

import 'package:fluffychat/config/themes.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/widgets/matrix.dart';
import 'package:fluffychat/widgets/presence_dot.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:matrix/matrix.dart';
// ignore: implementation_imports
import 'package:matrix/src/utils/cached_stream_controller.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../pages/chat_list/chat_list_fakes.dart';
import '../utils/merged_contacts/fake_rooms.dart' show setMergedContacts;

class FakeChatMatrix extends FakeMatrix {
  FakeChatMatrix(super.fakeClient, super.prefs);

  @override
  bool get isMultiAccount => false;
}

/// The presence updates of a client, counting who listens.
class CountingPresenceStream extends CachedStreamController<CachedPresence> {
  int listeners = 0;
  int everListened = 0;

  @override
  late final Stream<CachedPresence> stream = Stream.multi((listener) {
    listeners++;
    everListened++;
    final sub = super.stream.listen(listener.add);
    listener.onCancel = () {
      listeners--;
      return sub.cancel();
    };
  }, isBroadcast: true);
}

/// A chat list client that notes whose presence is asked for and followed.
class OnlineStatusClient extends FakeChatListClient {
  OnlineStatusClient(super.clientName, {required super.database});

  final fetched = <String>[];

  final _presenceStream = CountingPresenceStream();

  @override
  CountingPresenceStream get onPresenceChanged => _presenceStream;

  @override
  Future<CachedPresence> fetchCurrentPresence(
    String userId, {
    bool fetchOnlyFromCached = false,
  }) async {
    fetched.add(userId);
    return presences[userId] ?? CachedPresence.neverSeen(userId);
  }
}

/// Sam Example on iMessage and Xbox, linked as the contact `c_1`.
class OnlineStatusFixture {
  static const ghost = '@xbox_42:x';

  final OnlineStatusClient client;
  late final FakeChatListRoom imessage;
  late final FakeChatListRoom xbox;

  OnlineStatusFixture._(this.client);

  static Future<OnlineStatusFixture> create({
    String name = 'Sam Example',
    bool spaces = true,
  }) async {
    final fixture = OnlineStatusFixture._(
      await setUpFakeChatList(
        'online status widgets',
        create: (name, database) =>
            OnlineStatusClient(name, database: database),
      ),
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

  /// Links [contacts], each made by [person].
  void linkAll(Map<String, Map<String, Object?>> contacts) =>
      setMergedContacts(client, contacts);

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

  /// Adds [user] to [group] as a member, in memory.
  void addMember(
    Room group,
    String user,
    String name, {
    String membership = 'join',
  }) => group.setState(
    StrippedStateEvent(
      type: EventTypes.RoomMember,
      content: {'membership': membership, 'displayname': name},
      senderId: user,
      stateKey: user,
    ),
  );

  /// A group on [network] with nobody in it but the user and the bridge.
  FakeChatListRoom addGroup(
    String id, {
    String network = 'iMessage',
    String name = 'Game night',
  }) {
    final group = FakeChatListRoom(id: id, client: client);
    group.setState(
      StrippedStateEvent(
        type: EventTypes.RoomName,
        content: {'name': name},
        senderId: '@bridge:x',
        stateKey: '',
      ),
    );
    addFakeBridge(
      group,
      bot: '@${network.toLowerCase()}bot:x',
      network: network,
    );
    addMember(group, '@me:x', 'Gray');
    addMember(group, '@${network.toLowerCase()}bot:x', '$network bridge bot');
    client.serverMembers[id] = [];
    group.setMessages(const ['tonight?'], partner: '@me:x');
    client.rooms.add(group);
    return group;
  }

  /// A person on iMessage, as `@imessage_tel=3a+1312555[number]:x`, and on
  /// Xbox, as `@xbox_[number]:x`, linked as the contact `c_[number]`.
  Map<String, Object?> person(String number, String name, {String? choice}) {
    addChat('!im$number:x', name, iMessageOf(number), 'iMessage');
    addChat('!xb$number:x', name, '@xbox_$number:x', 'Xbox');
    return {
      'rooms': ['!im$number:x', '!xb$number:x'],
      'updated': 1,
      'online_status': ?choice,
    };
  }

  static String iMessageOf(String number) =>
      '@imessage_tel=3a+1312555$number:x';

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
  Future<void> show(
    WidgetTester tester,
    Widget page, {
    TextDirection? direction,
  }) async {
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
            child: Directionality(
              textDirection: direction ?? Directionality.of(context),
              child: child!,
            ),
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
    of: find.descendant(
      of: find.byType(AppBar),
      matching: find.byType(PresenceDot),
    ),
    matching: find.byType(AnimatedContainer),
  );
  if (dot.evaluate().isEmpty) return null;
  return (tester.widget<AnimatedContainer>(dot).decoration as BoxDecoration)
      .color;
}

/// Loads the app's font and icons, for text to be as wide as in the app.
Future<void> loadAppFonts() async {
  final text = FontLoader('GoogleSansFlex');
  for (final weight in ['Regular', 'Medium']) {
    text.addFont(
      Future.value(
        ByteData.sublistView(
          File(
            'assets/fonts/google_sans_flex/GoogleSansFlex-$weight.ttf',
          ).readAsBytesSync(),
        ),
      ),
    );
  }
  await text.load();
  final icons = File(
    '${File(Platform.resolvedExecutable).parent.parent.parent.path}'
    '/material_fonts/MaterialIcons-Regular.otf',
  );
  if (!icons.existsSync()) return;
  final loader = FontLoader('MaterialIcons')
    ..addFont(Future.value(ByteData.sublistView(icons.readAsBytesSync())));
  await loader.load();
}
