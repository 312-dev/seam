// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

// ignore_for_file: depend_on_referenced_packages

// Screenshots the chat app bar's network button as built (ChatNetworkButton
// and its menu), on the real chat page in the app's dark theme, to
// build/network_switcher_built/:
//
//   collapsed.png  phone, two networks
//   expanded.png   its menu open
//   single.png     a chat on one network, menu open
//   group.png      a bridged group, menu open
//   locked.png     replying to a message on the other network, menu open
//   desktop.png    the column layout on Windows, collapsed above and
//                  expanded below
//   sheet.png      all of them side by side
//
//   flutter test test/mockups/network_switcher_built_test.dart

import 'dart:io';
import 'dart:ui' as ui;

import 'package:fluffychat/config/themes.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pages/chat/chat.dart';
import 'package:fluffychat/pages/chat_list/chat_list.dart';
import 'package:fluffychat/widgets/layouts/two_column_layout.dart';
import 'package:fluffychat/widgets/matrix.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:image/image.dart' as img;
import 'package:material_ui/material_ui.dart';
import 'package:matrix/matrix.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../pages/chat_list/chat_list_fakes.dart';
import '../utils/merged_contacts/fake_rooms.dart' show setMergedContacts;
import '../widgets/online_status_harness.dart';

const _phone = Size(412, 915);
const _phoneDpr = 2.625;
const _desktop = Size(1280, 800);
const _desktopDpr = 1.5;

const _name = 'Maria Fernanda Castillo';
const _imGhost = '@imessage_tel=3a+13125550123:x';
const _gmGhost = '@gmessages_tel=3a+13125550123:x';
const _waGhost = '@whatsapp_tel=3a+13125550188:x';

/// A client that serves the network logos by media ID, so the spaces'
/// avatars load as they do in the app. Anything else is not found.
class _Client extends OnlineStatusClient {
  _Client(super.clientName, {required super.database});

  @override
  bool isLogged() => true;

  void serve(Map<String, Uint8List> media) {
    homeserver = Uri.parse('https://x.example');
    httpClient = MockClient((request) async {
      final path = request.url.path;
      if (path.endsWith('/versions')) {
        return http.Response(
          '{"versions":["v1.11"]}',
          200,
          headers: {'content-type': 'application/json'},
        );
      }
      for (final entry in media.entries) {
        if (path.endsWith('/x/${entry.key}')) {
          return http.Response.bytes(entry.value, 200);
        }
      }
      return http.Response('{"errcode":"M_NOT_FOUND"}', 404);
    });
  }
}

/// A stand-in network logo: a white speech bubble on [color].
Uint8List _logo(img.Color color) {
  final image = img.Image(width: 96, height: 96);
  img.fill(image, color: color);
  final white = img.ColorRgb8(255, 255, 255);
  img.fillCircle(image, x: 48, y: 44, radius: 26, color: white);
  img.fillPolygon(
    image,
    vertices: [img.Point(30, 56), img.Point(24, 76), img.Point(46, 64)],
    color: white,
  );
  return img.encodePng(image);
}

void main() {
  late _Client client;
  final out = Directory('build/network_switcher_built');

  setUpAll(() async {
    await loadAppFonts();
    out.createSync(recursive: true);
  });

  setUp(() async {
    client = await setUpFakeChatList(
      'network switcher mockup',
      create: (name, database) => _Client(name, database: database),
    );
    client.serve({
      'imessage': _logo(img.ColorRgb8(0x34, 0xC7, 0x59)),
      'gmessages': _logo(img.ColorRgb8(0x1A, 0x73, 0xE8)),
      'whatsapp': _logo(img.ColorRgb8(0x25, 0xD3, 0x66)),
    });
    final now = DateTime(2026, 11, 30, 18, 40);
    FakeChatListRoom chat(
      String id,
      String name,
      String ghost,
      String network,
      String bot,
      List<String> messages,
      DateTime end,
    ) {
      final room = addFakeChat(client, id, name, partner: ghost);
      addFakeBridge(room, bot: bot, network: network);
      room.setMessages(messages, partner: ghost, end: end);
      return room;
    }

    chat('!im:x', _name, _imGhost, 'iMessage', '@imessagebot:x', const [
      'are we still on for saturday?',
      'yes! 7 at the usual place',
      'perfect, I will bring the board games',
    ], now.subtract(const Duration(minutes: 20)));
    chat('!gm:x', _name, _gmGhost, 'Google Messages', '@gmessagesbot:x', const [
      'running 10 min late',
      'no worries, grabbing a table',
    ], now);
    chat('!wa:x', 'Payton Hill', _waGhost, 'WhatsApp', '@whatsappbot:x', const [
      'did you see the game last night?',
      'unreal ending',
    ], now);
    final grp = FakeChatListRoom(id: '!grp:x', client: client);
    grp.setState(
      StrippedStateEvent(
        type: EventTypes.RoomName,
        content: {'name': 'Game night'},
        senderId: '@imessagebot:x',
        stateKey: '',
      ),
    );
    addFakeBridge(grp);
    for (final (user, name) in [
      ('@me:x', 'Gray'),
      ('@imessagebot:x', 'iMessage bridge bot'),
      (_imGhost, _name),
      ('@imessage_tel=3a+13125550144:x', 'Drew Andersen'),
      ('@imessage_tel=3a+13125550155:x', 'Harrison Young'),
    ]) {
      grp.setState(
        StrippedStateEvent(
          type: EventTypes.RoomMember,
          content: {'membership': 'join', 'displayname': name},
          senderId: user,
          stateKey: user,
        ),
      );
    }
    client.serverMembers['!grp:x'] = [];
    grp.setMessages(
      const ['who is hosting this week?', 'my place, 7pm'],
      partner: '@imessage_tel=3a+13125550144:x',
      end: now,
    );
    client.rooms.add(grp);
    for (final (id, name, media, children) in [
      ('!sp-im:x', 'iMessage', 'imessage', ['!im:x', '!grp:x']),
      ('!sp-gm:x', 'Google Messages', 'gmessages', ['!gm:x']),
      ('!sp-wa:x', 'WhatsApp', 'whatsapp', ['!wa:x']),
    ]) {
      addFakeSpace(client, id, name, children).setState(
        StrippedStateEvent(
          type: EventTypes.RoomAvatar,
          content: {'url': 'mxc://x/$media'},
          senderId: '@bridge:x',
          stateKey: '',
        ),
      );
    }
    // Maria on iMessage and Google Messages, linked; iMessage by default.
    setMergedContacts(client, {
      'c_1': {
        'rooms': ['!im:x', '!gm:x'],
        'send_via': '!im:x',
        'updated': 1,
      },
    });
  });

  tearDown(() => tearDownFakeChatList(client));

  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 8; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)),
      );
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  Future<void> render(
    WidgetTester tester,
    String name, {
    required ChatPage page,
    bool open = false,
    bool desktop = false,
    bool replying = false,
  }) async {
    // Desktop menu rows (44 dp, 20 dp icons) follow the platform.
    if (desktop) debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    final size = desktop ? _desktop : _phone;
    final dpr = desktop ? _desktopDpr : _phoneDpr;
    tester.view.physicalSize = size * dpr;
    tester.view.devicePixelRatio = dpr;
    addTearDown(tester.view.reset);
    // Real shadows: tests otherwise draw each one as a black outline. Put
    // back before the test ends, which checks it.
    debugDisableShadows = false;
    final prefs = await SharedPreferences.getInstance();
    final stage = page;
    final router = GoRouter(
      initialLocation: '/rooms/chat',
      routes: [
        GoRoute(
          path: '/rooms',
          builder: (_, _) => const Scaffold(body: Text('chat list')),
          routes: [
            GoRoute(
              path: 'chat',
              builder: (_, _) => desktop
                  ? TwoColumnLayout(
                      mainView: ChatList(
                        activeChat: page.roomId,
                        displayNavigationRail: true,
                      ),
                      sideView: stage,
                    )
                  : stage,
            ),
          ],
        ),
      ],
    );
    await tester.pumpWidget(
      RepaintBoundary(
        key: const ValueKey('shot'),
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
    await settle(tester);
    if (replying) {
      final chat = tester.state<ChatController>(find.byType(ChatPageWithRoom));
      chat.replyAction(
        replyTo: chat.timeline!.events.firstWhere(
          (event) => event.roomId == '!gm:x' && event.senderId != '@me:x',
        ),
      );
      await settle(tester);
    }
    if (open) {
      await tester.tap(find.byKey(const ValueKey('network-menu-button')));
      await settle(tester);
    }
    await settle(tester);
    final boundary = tester.renderObject<RenderRepaintBoundary>(
      find.byKey(const ValueKey('shot')),
    );
    await tester.runAsync(() async {
      final image = await boundary.toImage(pixelRatio: dpr);
      final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
      File(
        '${out.path}/$name.png',
      ).writeAsBytesSync(bytes!.buffer.asUint8List());
      image.dispose();
    });
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 11));
    debugDisableShadows = true;
    debugDefaultTargetPlatformOverride = null;
  }

  const merged = ChatPage(roomId: '!im:x', contactId: 'c_1');

  testWidgets(
    'collapsed',
    (tester) => render(tester, 'collapsed', page: merged),
  );
  testWidgets(
    'expanded',
    (tester) => render(tester, 'expanded', page: merged, open: true),
  );
  testWidgets(
    'single network',
    (tester) => render(
      tester,
      'single',
      page: const ChatPage(roomId: '!wa:x'),
      open: true,
    ),
  );
  testWidgets(
    'group',
    (tester) => render(
      tester,
      'group',
      page: const ChatPage(roomId: '!grp:x'),
      open: true,
    ),
  );
  testWidgets(
    'locked while replying',
    (tester) =>
        render(tester, 'locked', page: merged, open: true, replying: true),
  );
  testWidgets(
    'desktop collapsed',
    (tester) =>
        render(tester, 'desktop_collapsed', page: merged, desktop: true),
  );
  testWidgets(
    'desktop expanded',
    (tester) => render(
      tester,
      'desktop_expanded',
      page: merged,
      desktop: true,
      open: true,
    ),
  );

  img.Image read(String name) =>
      img.decodePng(File('${out.path}/$name.png').readAsBytesSync())!;

  img.Image labelled(List<(String, img.Image)> frames, {int gap = 48}) {
    final width = frames.fold(gap, (w, f) => w + f.$2.width + gap);
    final height =
        frames.fold(0, (h, f) => h > f.$2.height ? h : f.$2.height) + gap * 3;
    final sheet = img.Image(width: width, height: height);
    img.fill(sheet, color: img.ColorRgb8(18, 18, 20));
    var x = gap;
    for (final (label, frame) in frames) {
      img.drawString(
        sheet,
        label,
        font: img.arial48,
        x: x,
        y: gap ~/ 2,
        color: img.ColorRgb8(230, 230, 230),
      );
      img.compositeImage(sheet, frame, dstX: x, dstY: gap * 2);
      x += frame.width + gap;
    }
    return sheet;
  }

  test('desktop.png and sheet.png', () {
    final desktopA = read('desktop_collapsed');
    final desktopB = read('desktop_expanded');
    final desktop = img.Image(
      width: desktopA.width,
      height: desktopA.height * 2 + 24,
    );
    img.fill(desktop, color: img.ColorRgb8(18, 18, 20));
    img.compositeImage(desktop, desktopA);
    img.compositeImage(desktop, desktopB, dstY: desktopA.height + 24);
    File('${out.path}/desktop.png').writeAsBytesSync(img.encodePng(desktop));

    final phones = labelled([
      for (final name in ['collapsed', 'expanded', 'single', 'group', 'locked'])
        (name, read(name)),
    ]);
    final desktops = labelled([
      ('desktop collapsed', desktopA),
      ('desktop expanded', desktopB),
    ]);
    final sheet = img.Image(
      width: phones.width > desktops.width ? phones.width : desktops.width,
      height: phones.height + desktops.height,
    );
    img.fill(sheet, color: img.ColorRgb8(18, 18, 20));
    img.compositeImage(sheet, phones);
    img.compositeImage(sheet, desktops, dstY: phones.height);
    File('${out.path}/sheet.png').writeAsBytesSync(img.encodePng(sheet));
  });
}
