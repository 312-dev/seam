// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

// ignore_for_file: depend_on_referenced_packages, implementation_imports

// Renders New chat for a person with chats on two networks, then the
// people a second pick cannot reach, on the real compose page and theme,
// to build/new_chat/<n>_<step>.png:
//
//   flutter test test/mockups/new_chat_consolidate_test.dart

import 'dart:io';
import 'dart:ui' as ui;

import 'package:fluffychat/config/themes.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pages/new_private_chat/new_private_chat.dart';
import 'package:fluffychat/utils/bridge_provisioning.dart';
import 'package:fluffychat/utils/new_chat/new_chat_people.dart';
import 'package:fluffychat/utils/new_chat/new_chat_search.dart';
import 'package:fluffychat/utils/new_chat/new_group.dart';
import 'package:fluffychat/widgets/matrix.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:matrix/matrix.dart';
import 'package:matrix/src/models/timeline_chunk.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../pages/chat_list/chat_list_fakes.dart';
import '../utils/merged_contacts/fake_rooms.dart' show setMergedContacts;

const _imessage = BridgeInfo(
  name: 'imessage',
  networkId: 'imessage',
  displayName: 'iMessage',
  icon: null,
  loginId: 'l-imessage',
  bridgeBot: '@imessagebot:x',
  spaceRoomId: '!im-space:x',
);
const _gmessages = BridgeInfo(
  name: 'gmessages',
  networkId: 'gmessages',
  displayName: 'Google Messages',
  icon: null,
  loginId: 'l-gmessages',
  bridgeBot: '@gmessagesbot:x',
  spaceRoomId: '!gm-space:x',
);
const _xbox = BridgeInfo(
  name: 'xbox',
  networkId: 'xbox',
  displayName: 'Xbox',
  icon: null,
  loginId: 'l-xbox',
);
const _phone = '+14045550123';

class _Delivery extends NewChatDelivery {
  @override
  Future<void> loadSources(Client client, NewChatSources sources) async {
    sources.bridges = const [_imessage, _gmessages, _xbox];
    sources.bridgeContacts = [
      for (final ghost in ['h1', 'h2'])
        BridgeContactInput(
          _gmessages,
          BridgeUser(
            id: ghost,
            name: 'Harrison Young',
            identifiers: const ['tel:$_phone'],
            mxid: '@gmessages_$ghost:x',
          ),
        ),
      const BridgeContactInput(
        _xbox,
        BridgeUser(id: 'd1', name: 'Drewster', mxid: '@xbox_d1:x'),
      ),
      const BridgeContactInput(
        _gmessages,
        BridgeUser(
          id: 'dr',
          name: 'Drew Andersen',
          identifiers: ['tel:+14045550188'],
        ),
      ),
    ];
    sources.onChanged();
  }

  @override
  Future<bool> hasBridges(Client client) async => true;

  @override
  Future<BridgeLookups> lookupsOn(Client client, BridgeInfo bridge) async =>
      BridgeLookups.knownFor(bridge);

  @override
  Future<BridgeGroupType?> groupTypeOn(
    Client client,
    BridgeInfo bridge,
  ) async => bridge.name == 'xbox'
      ? null
      : const BridgeGroupType(id: 'group', nameAllowed: true);

  @override
  Future<BridgeUser?> resolveOnNetwork(
    Client client,
    BridgeInfo bridge,
    String identifier,
  ) async => identifier == _phone
      ? BridgeUser(
          id: '${bridge.name}-h',
          dmRoomId: bridge.name == 'imessage' ? '!h-im:x' : '!h-gm1:x',
        )
      : null;

  @override
  Future<Timeline> openTimeline(
    ExistingChat chat, {
    void Function()? onUpdate,
  }) async => Timeline(
    room: chat.room,
    chunk: TimelineChunk(events: []),
  );
}

void main() {
  late FakeChatListClient client;

  setUpAll(() async {
    final loader = FontLoader('GoogleSansFlex');
    for (final weight in ['Regular', 'Medium', 'SemiBold', 'Bold']) {
      loader.addFont(
        Future.value(
          ByteData.sublistView(
            File(
              'assets/fonts/google_sans_flex/GoogleSansFlex-$weight.ttf',
            ).readAsBytesSync(),
          ),
        ),
      );
    }
    await loader.load();
    final icons = File(
      '${File(Platform.resolvedExecutable).parent.parent.parent.path}'
      '/material_fonts/MaterialIcons-Regular.otf',
    );
    if (icons.existsSync()) {
      final iconLoader = FontLoader('MaterialIcons')
        ..addFont(Future.value(ByteData.sublistView(icons.readAsBytesSync())));
      await iconLoader.load();
    }
  });

  setUp(() async {
    client = await setUpFakeChatList('new chat consolidate');
    Room space(String id, String name, String bot) {
      final room = Room(id: id, client: client);
      room.setState(
        StrippedStateEvent(
          type: EventTypes.RoomCreate,
          content: {'type': RoomCreationTypes.mSpace},
          senderId: bot,
          stateKey: '',
        ),
      );
      room.setState(
        StrippedStateEvent(
          type: EventTypes.RoomName,
          content: {'name': name},
          senderId: bot,
          stateKey: '',
        ),
      );
      client.rooms.add(room);
      return room;
    }

    final imSpace = space('!im-space:x', 'iMessage', _imessage.bridgeBot!);
    final gmSpace = space(
      '!gm-space:x',
      'Google Messages',
      _gmessages.bridgeBot!,
    );
    void inSpace(Room space, Room room) => space.setState(
      StrippedStateEvent(
        type: EventTypes.SpaceChild,
        content: {
          'via': ['x'],
        },
        senderId: '@me:x',
        stateKey: room.id,
      ),
    );
    final now = DateTime.now();
    final hIm = addFakeChat(
      client,
      '!h-im:x',
      'Harrison Young',
      partner: '@imessage_h:x',
      lastMessageTime: now.subtract(const Duration(hours: 1)),
    );
    final hGm1 = addFakeChat(
      client,
      '!h-gm1:x',
      'Harrison Young',
      partner: '@gmessages_h1:x',
      lastMessageTime: now.subtract(const Duration(hours: 2)),
    );
    final hGm2 = addFakeChat(
      client,
      '!h-gm2:x',
      'Harrison Young',
      partner: '@gmessages_h2:x',
      lastMessageTime: now.subtract(const Duration(hours: 3)),
    );
    final group = addFakeChat(
      client,
      '!g-drew:x',
      'Drew Andersen, Harrison Young',
      lastMessageTime: now.subtract(const Duration(minutes: 5)),
    );
    final nick = addFakeChat(
      client,
      '!g-nick:x',
      'Nick Andrist, Harrison Young',
      lastMessageTime: now.subtract(const Duration(days: 1)),
    );
    for (final (room, bot) in [
      (hIm, _imessage.bridgeBot!),
      (hGm1, _gmessages.bridgeBot!),
      (hGm2, _gmessages.bridgeBot!),
      (group, _imessage.bridgeBot!),
      (nick, _imessage.bridgeBot!),
    ]) {
      addFakeBridge(room, bot: bot);
    }
    // The groups have their people in them.
    for (final (room, people) in [
      (group, ['@imessage_drew:x', '@imessage_h:x']),
      (nick, ['@imessage_nick:x', '@imessage_h:x']),
    ]) {
      for (final id in [...people, '@me:x']) {
        room.setState(
          StrippedStateEvent(
            type: EventTypes.RoomMember,
            content: {'membership': 'join'},
            senderId: id,
            stateKey: id,
          ),
        );
      }
    }
    inSpace(imSpace, hIm);
    inSpace(gmSpace, hGm1);
    inSpace(gmSpace, hGm2);
    inSpace(imSpace, group);
    inSpace(imSpace, nick);
    setMergedContacts(client, {
      'c_h': {
        'rooms': ['!h-im:x', '!h-gm1:x'],
        'send_via': '!h-im:x',
        'identifier': {'type': 'phone', 'value': _phone},
        'updated': 1,
      },
    });
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMessageHandler(
          'dev.flutter.pigeon.wakelock_plus_platform_interface.WakelockPlusApi.toggle',
          (_) async =>
              const StandardMessageCodec().encodeMessage(<Object?>[null]),
        );
  });

  tearDown(() => tearDownFakeChatList(client));

  testWidgets('new chat consolidated, dark', (tester) async {
    final out = Directory('build/new_chat')..createSync(recursive: true);
    tester.view.physicalSize = const Size(412 * 2, 760 * 2);
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);
    final prefs = await SharedPreferences.getInstance();
    final router = GoRouter(
      initialLocation: '/',
      routes: [
        GoRoute(
          path: '/',
          builder: (_, _) =>
              NewPrivateChat(deeplink: null, delivery: _Delivery()),
        ),
      ],
    );
    await tester.pumpWidget(
      RepaintBoundary(
        key: const ValueKey('shot'),
        child: Provider<MatrixState>.value(
          value: FakeMatrix(client, prefs),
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
    final toField = find.byKey(const ValueKey('compose-to'));
    var n = 0;
    Future<void> shot(String name) async {
      final boundary = tester.renderObject<RenderRepaintBoundary>(
        find.byKey(const ValueKey('shot')),
      );
      await tester.runAsync(() async {
        final image = await boundary.toImage(pixelRatio: 2);
        final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
        File(
          '${out.path}/${n++}_$name.png',
        ).writeAsBytesSync(bytes!.buffer.asUint8List());
        image.dispose();
      });
    }

    Future<void> type(String text) async {
      await tester.enterText(toField, text);
      await tester.pump(const Duration(milliseconds: 600));
      await tester.pumpAndSettle();
    }

    await type('har');
    await shot('har');
    await type('harr');
    await shot('harr');
    await tester.tap(find.text('Harrison Young').first);
    await tester.pumpAndSettle();
    await shot('picked');
    await type('dr');
    await shot('second_pick_hidden');
    await tester.tap(
      find.descendant(
        of: find.byType(TextButton),
        matching: find.textContaining('on iMessage'),
      ),
    );
    await tester.pumpAndSettle();
    await shot('second_pick_revealed');
    // A group chat picked instead: locked in, with no field to type in.
    await tester.tap(find.byTooltip('Remove').first);
    await tester.pumpAndSettle();
    await type('harr');
    await tester.tap(find.text('Drew Andersen, Harrison Young'));
    await tester.pumpAndSettle();
    await shot('group_locked');
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 11));
  });
}
