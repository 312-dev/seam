// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

// ignore_for_file: depend_on_referenced_packages

// Renders the iMessage send-from address as built, the From item nested
// under the network menu's selected iMessage row, the submenu of addresses
// it opens, and the address warning, on the real chat page and
// theme, opened by tapping as a person would, to build/send_from/. The
// bridge's state follows its contract v1 (net.graysons.imessage.handles),
// served as a state event or as the endpoint's answer by a fake HTTP
// client. The people and addresses are made up.
//
// Files are <size>_<brightness>_<frame>.png, <size> phone (412x900) or
// desktop (1100x800, two columns on Windows), and
// <size>_<brightness>_sheet.png with every frame side by side:
//
//   addressed  Sam wrote to the phone number, which replies come from
//   submenu    the From item tapped: on a phone a page in the menu's place
//              with a back row, on desktop a cascade beside the menu;
//              Automatic checked, then each address
//   chosen     the email, last used on the user's iPhone or Mac
//   warning    then send pressed: the address warning
//   sms        an SMS chat: its address, disabled, no chevron
//   checking   no state event, the bridge not yet answered
//   group      a group: no From item
//
//   flutter test test/mockups/send_from_test.dart

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:fluffychat/config/setting_keys.dart';
import 'package:fluffychat/config/themes.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pages/chat/chat.dart';
import 'package:fluffychat/pages/chat_list/chat_list.dart';
import 'package:fluffychat/utils/send_warning/imessage_handles_contract.dart';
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

const _name = 'Sam Lee';
const _imGhost = '@imessage_tel=3a+15550100077:x';
const _gmGhost = '@gmessages_tel=3a+15550100077:x';
const _phoneHandle = 'tel:+15550100001';
const _emailHandle = 'mailto:gray@example.com';

Map<String, Object?> _v1({
  String sendFrom = _phoneHandle,
  String reason = 'addressed',
  String? chosenBy,
  String? addressed = _phoneHandle,
  String? theirAddress = 'tel:+15550100077',
  List<String> available = const [_phoneHandle, _emailHandle],
  bool changeable = true,
  String service = 'iMessage',
}) => {
  'version': 1,
  'service': service,
  'send_from': sendFrom,
  'reason': reason,
  'chosen_by': chosenBy,
  'addressed': addressed,
  'their_address': theirAddress,
  'available': available,
  'changeable': changeable,
};

/// The state event of each frame's chat; null: none yet.
final Map<String, Map<String, Object?>?> _states = {
  'addressed': _v1(),
  'submenu': _v1(),
  'chosen': _v1(
    sendFrom: _emailHandle,
    reason: 'chosen',
    chosenBy: 'apple_device',
  ),
  'warning': _v1(
    sendFrom: _emailHandle,
    reason: 'chosen',
    chosenBy: 'apple_device',
  ),
  // SMS: the login's preferred address, here the email; whom they wrote
  // to unknown; not changeable.
  'sms': _v1(
    service: 'SMS',
    sendFrom: _emailHandle,
    reason: 'sms',
    addressed: null,
    theirAddress: null,
    changeable: false,
  ),
  'checking': null,
  'group': null,
};

const _frames = [
  'addressed',
  'submenu',
  'chosen',
  'warning',
  'sms',
  'checking',
  'group',
];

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

/// A client that serves the network logos, and the bridge's send_handle
/// endpoint, whose GET waits on [holdGet].
class _Client extends OnlineStatusClient {
  _Client(super.clientName, {required super.database});

  @override
  bool isLogged() => true;

  Completer<void>? holdGet;

  void serve(Map<String, Uint8List> media) {
    homeserver = Uri.parse('https://x.example');
    accessToken = 'token';
    httpClient = MockClient((request) async {
      final path = request.url.path;
      if (path.endsWith('/versions')) {
        return http.Response(
          '{"versions":["v1.11"]}',
          200,
          headers: {'content-type': 'application/json'},
        );
      }
      if (path.contains('/v3/send_handle/')) {
        await holdGet?.future;
        return http.Response(jsonEncode(_v1()), 200);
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

void main() {
  late _Client client;
  late FakeChatListRoom imessage;
  final out = Directory('build/send_from');

  setUpAll(() async {
    await loadAppFonts();
    out.createSync(recursive: true);
  });

  setUp(() async {
    client = await setUpFakeChatList(
      'send from mockup',
      create: (name, database) => _Client(name, database: database),
    );
    await AppSettings.sendTypingNotifications.setItem(false);
    client.serve({
      'imessage': _logo(img.ColorRgb8(0x34, 0xC7, 0x59)),
      'gmessages': _logo(img.ColorRgb8(0x1A, 0x73, 0xE8)),
    });
    final now = DateTime.now();
    imessage = addFakeChat(client, '!sam-im:x', _name, partner: _imGhost);
    addFakeBridge(imessage, bot: '@imessagebot:x', network: 'iMessage');
    final gmessages = addFakeChat(
      client,
      '!sam-gm:x',
      _name,
      partner: _gmGhost,
    );
    addFakeBridge(
      gmessages,
      bot: '@gmessagesbot:x',
      network: 'Google Messages',
    );
    final group = FakeChatListRoom(id: '!hike:x', client: client);
    group.setState(
      StrippedStateEvent(
        type: EventTypes.RoomName,
        content: {'name': 'Hiking crew'},
        senderId: '@imessagebot:x',
        stateKey: '',
      ),
    );
    addFakeBridge(group);
    for (final (user, name) in [
      ('@me:x', 'Gray'),
      ('@imessagebot:x', 'iMessage bridge bot'),
      (_imGhost, _name),
      ('@imessage_tel=3a+15550100088:x', 'Alex Kim'),
    ]) {
      group.setState(
        StrippedStateEvent(
          type: EventTypes.RoomMember,
          content: {'membership': 'join', 'displayname': name},
          senderId: user,
          stateKey: user,
        ),
      );
    }
    client.serverMembers['!hike:x'] = [];
    group.setMessages(
      const ['trail opens at 8', 'see you all there'],
      partner: '@imessage_tel=3a+15550100088:x',
      end: now.subtract(const Duration(minutes: 30)),
    );
    client.rooms.add(group);
    for (final (id, name, media, children) in [
      ('!sp-im:x', 'iMessage', 'imessage', ['!sam-im:x', '!hike:x']),
      ('!sp-gm:x', 'Google Messages', 'gmessages', ['!sam-gm:x']),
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
    gmessages.setMessages(
      const ['hey, long week', 'tell me about it'],
      partner: _gmGhost,
      end: now.subtract(const Duration(days: 2)),
    );
    imessage.setMessages(
      const [
        'Are you around Saturday?',
        'Should be, what is up?',
        'Hike at the reservoir, 9am?',
      ],
      partner: _imGhost,
      end: now.subtract(const Duration(minutes: 12)),
    );
    setMergedContacts(client, {
      'c_1': {
        'rooms': ['!sam-im:x', '!sam-gm:x'],
        'send_via': '!sam-im:x',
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
    String frame, {
    required bool desktop,
    required Brightness brightness,
  }) async {
    if (desktop) debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    final size = desktop ? const Size(1100, 800) : const Size(412, 900);
    const dpr = 2.0;
    tester.view.physicalSize = size * dpr;
    tester.view.devicePixelRatio = dpr;
    addTearDown(tester.view.reset);
    debugDisableShadows = false;
    final state = _states[frame];
    if (state != null) {
      imessage.setState(
        StrippedStateEvent(
          type: handlesStateType,
          content: state,
          senderId: '@imessagebot:x',
          stateKey: handlesStateKey,
        ),
      );
    }
    if (frame == 'checking') client.holdGet = Completer();
    final prefs = await SharedPreferences.getInstance();
    final page = frame == 'group'
        ? const ChatPage(roomId: '!hike:x')
        : const ChatPage(roomId: '!sam-im:x', contactId: 'c_1');
    final router = GoRouter(
      initialLocation: '/rooms/page',
      routes: [
        GoRoute(
          path: '/rooms',
          builder: (_, _) => const Scaffold(body: Text('chat list')),
          routes: [
            GoRoute(
              path: 'page',
              builder: (_, _) => desktop
                  ? TwoColumnLayout(
                      mainView: ChatList(
                        activeChat: frame == 'group'
                            ? '!hike:x'
                            : 'contact:c_1',
                        displayNavigationRail: true,
                      ),
                      sideView: page,
                    )
                  : page,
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
              data: FluffyThemes.buildTheme(context, brightness),
              child: child!,
            ),
          ),
        ),
      ),
    );
    await settle(tester);
    if (frame == 'warning') {
      await tester.enterText(
        find.byKey(const Key('chat_input_field')),
        'Sounds good, see you there',
      );
      await settle(tester);
      await tester.tap(find.byKey(const Key('send_button')));
    } else {
      await tester.tap(find.byKey(const ValueKey('network-menu-button')));
      if (frame == 'submenu') {
        await settle(tester);
        await tester.tap(find.byKey(const ValueKey('send-from-item')));
      }
    }
    await settle(tester);
    final boundary = tester.renderObject<RenderRepaintBoundary>(
      find.byKey(const ValueKey('shot')),
    );
    final name = '${desktop ? 'desktop' : 'phone'}_${brightness.name}_$frame';
    await tester.runAsync(() async {
      final image = await boundary.toImage(pixelRatio: dpr);
      final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
      File(
        '${out.path}/$name.png',
      ).writeAsBytesSync(bytes!.buffer.asUint8List());
      image.dispose();
    });
    // The held answer lets its request finish, and its timeout go.
    client.holdGet?.complete();
    client.holdGet = null;
    await settle(tester);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 11));
    debugDisableShadows = true;
    debugDefaultTargetPlatformOverride = null;
  }

  for (final desktop in [false, true]) {
    for (final brightness in Brightness.values) {
      final label = '${desktop ? 'desktop' : 'phone'} ${brightness.name}';
      for (final frame in _frames) {
        testWidgets(
          '$frame, $label',
          (tester) =>
              render(tester, frame, desktop: desktop, brightness: brightness),
        );
      }
    }
  }

  for (final size in ['phone', 'desktop']) {
    for (final brightness in Brightness.values) {
      test('${size}_${brightness.name}_sheet.png', () {
        const gap = 48;
        final shots = [
          for (final frame in _frames)
            (
              frame,
              img.decodePng(
                File(
                  '${out.path}/${size}_${brightness.name}_$frame.png',
                ).readAsBytesSync(),
              )!,
            ),
        ];
        // Phones in one row; desktops three to a row.
        final perRow = size == 'phone' ? shots.length : 3;
        final w = shots.first.$2.width;
        final h = shots.first.$2.height;
        final rows = (shots.length / perRow).ceil();
        final sheet = img.Image(
          width: gap + perRow * (w + gap),
          height: rows * (h + gap * 3),
        );
        img.fill(sheet, color: img.ColorRgb8(18, 18, 20));
        for (var i = 0; i < shots.length; i++) {
          final x = gap + (i % perRow) * (w + gap);
          final y = (i ~/ perRow) * (h + gap * 3);
          img.drawString(
            sheet,
            shots[i].$1,
            font: img.arial48,
            x: x,
            y: y + gap ~/ 2,
            color: img.ColorRgb8(230, 230, 230),
          );
          img.compositeImage(sheet, shots[i].$2, dstX: x, dstY: y + gap * 2);
        }
        File(
          '${out.path}/${size}_${brightness.name}_sheet.png',
        ).writeAsBytesSync(img.encodePng(sheet));
      });
    }
  }
}
