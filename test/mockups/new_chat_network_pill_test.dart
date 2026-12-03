// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

// ignore_for_file: depend_on_referenced_packages

// Renders New chat's results for numbers on Grayson's bridges, through the
// real bridge calls against a stand-in proxy, on the real page and theme,
// to build/new_chat_network_pill/<variant>/:
//
//   <size>_<brightness>_list.png     "224 555": Sal on iMessage and Google
//                                    Messages, Pat on Google Messages only,
//                                    Dana still being checked on iMessage
//   <size>_<brightness>_open.png     Sal's network menu open (where the
//                                    rows have no menu, Sal picked)
//   <size>_<brightness>_open_single.png  Pat's pill tapped: one network
//                                    and nothing else to offer, so its
//                                    chevron is disabled and it does not
//                                    open
//   <size>_<brightness>_nomatch.png  a typed number no network reaches
//   <size>_<brightness>_open_failed.png  Robin's menu open: Google Messages,
//                                    and iMessage "Couldn't check"
//
// <size> is phone (412x900) or desktop (1100x800, the two-column layout);
// <variant> is NETWORK_PILL_VARIANT, "after" unless set:
//
//   NETWORK_PILL_VARIANT=before flutter test test/mockups/new_chat_network_pill_test.dart

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:fluffychat/config/themes.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pages/chat_list/chat_list.dart';
import 'package:fluffychat/pages/new_private_chat/new_private_chat.dart';
import 'package:fluffychat/utils/message_effects.dart';
import 'package:fluffychat/utils/new_chat/new_group.dart';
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
import '../widgets/online_status_harness.dart';

const _proxy = '/_matrix/client/unstable/net.graysons.bridge';
const _bridges = {
  'imessage': 'iMessage',
  'gmessages': 'Google Messages',
  'telegram': 'Telegram',
};

const _sal = '+12245550142';
const _pat = '+12245550177';
const _dana = '+12245550199';
const _robin = '+13125550188';

http.Response _json(int status, Object body) => http.Response(
  jsonEncode(body),
  status,
  headers: {'content-type': 'application/json'},
);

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

/// A logged-in client whose homeserver answers the bridge proxy as
/// Grayson's does, and serves the networks' logos.
class _Client extends OnlineStatusClient {
  _Client(super.clientName, {required super.database});

  @override
  bool isLogged() => true;

  /// Dana's lookup on iMessage, which never answers.
  final _danaOnImessage = Completer<http.Response>();

  late final Map<String, Uint8List> _logos = {
    'imessage': _logo(img.ColorRgb8(0x34, 0xC7, 0x59)),
    'gmessages': _logo(img.ColorRgb8(0x1A, 0x73, 0xE8)),
    'telegram': _logo(img.ColorRgb8(0x2A, 0xAB, 0xEE)),
  };

  void serve() {
    homeserver = Uri.parse('https://x.example');
    accessToken = 'token';
    httpClient = MockClient(_handle);
  }

  Future<http.Response> _handle(http.Request request) async {
    final path = request.url.path;
    if (path.endsWith('/versions')) {
      return _json(200, {
        'versions': ['v1.11'],
      });
    }
    if (path == '/_matrix/client/v3/user_directory/search') {
      return _json(200, {'limited': false, 'results': []});
    }
    for (final MapEntry(:key, :value) in _logos.entries) {
      if (path.endsWith('/x/$key')) return http.Response.bytes(value, 200);
    }
    if (!path.startsWith('$_proxy/')) {
      return _json(404, {'errcode': 'M_NOT_FOUND'});
    }
    final segments = path.substring(_proxy.length + 1).split('/');
    final bridge = segments.first;
    final endpoint = segments.skip(2).map(Uri.decodeComponent).join('/');
    if (!_bridges.containsKey(bridge)) {
      return _json(502, {'errcode': 'M_UNKNOWN', 'error': 'not set up'});
    }
    switch (endpoint) {
      case 'whoami':
        return _json(200, {
          'network': {'displayname': _bridges[bridge], 'network_id': bridge},
          'bridge_bot': '@${bridge}bot:x',
          'logins': [
            {'id': 'login-$bridge', 'space_room': '!sp-$bridge:x'},
          ],
        });
      case 'capabilities':
        return _json(200, {
          'resolve_identifier': {
            'create_dm': true,
            'lookup_phone': true,
            if (bridge == 'gmessages') 'contact_list': true,
          },
        });
      case 'contacts':
        if (bridge != 'gmessages') {
          return _json(404, {'errcode': 'M_UNRECOGNIZED'});
        }
        return _json(200, {
          'contacts': [
            for (final (id, name, phone) in [
              ('sal', 'Sal Moreno', _sal),
              ('pat', 'Pat Okafor', _pat),
              ('dana', 'Dana Whitfield', _dana),
              ('robin', 'Robin Ellis', _robin),
            ])
              {
                'id': id,
                'name': name,
                'identifiers': ['tel:$phone'],
                'mxid': '@gmessages_$id:x',
                if (id == 'sal') 'dm_room_mxid': '!sal-gm:x',
              },
          ],
        });
    }
    if (endpoint.startsWith('resolve_identifier/')) {
      final number = endpoint.substring('resolve_identifier/'.length);
      if (bridge == 'imessage' && number == _sal) {
        return _json(200, {
          'id': 'tel:$_sal',
          'mxid': '@imessage_sal:x',
          'dm_room_mxid': '!sal-im:x',
        });
      }
      if (bridge == 'imessage' && number == _dana) {
        return _danaOnImessage.future;
      }
      // As the iMessage bridge answers for a number not on iMessage.
      if (bridge == 'imessage' && number == _robin) {
        return _json(500, {
          'errcode': 'M_UNKNOWN',
          'error': 'Internal error resolving identifier',
        });
      }
      return _json(404, {'errcode': 'M_NOT_FOUND', 'error': 'not found'});
    }
    return _json(404, {'errcode': 'M_UNRECOGNIZED'});
  }
}

class _Delivery extends NewChatDelivery {
  @override
  Future<void> sendText(
    Room room,
    String text, {
    MessageEffect? effect,
  }) async {}
}

void main() {
  late _Client client;
  final variant = Platform.environment['NETWORK_PILL_VARIANT'] ?? 'after';
  final out = Directory('build/new_chat_network_pill/$variant');

  setUpAll(() async {
    await loadAppFonts();
    out.createSync(recursive: true);
  });

  setUp(() async {
    client = await setUpFakeChatList(
      'network pill mockup',
      create: (name, database) => _Client(name, database: database),
    );
    client.serve();
    final now = DateTime.now();
    // Sal: iMessage two hours ago, Google Messages yesterday.
    final salIm = addFakeChat(
      client,
      '!sal-im:x',
      'Sal Moreno',
      partner: '@imessage_sal:x',
    );
    addFakeBridge(salIm, bot: '@imessagebot:x', network: 'iMessage');
    salIm.setMessages(
      const ['see you at 7?', 'yes, table for four'],
      partner: '@imessage_sal:x',
      end: now.subtract(const Duration(hours: 2)),
    );
    final salGm = addFakeChat(
      client,
      '!sal-gm:x',
      'Sal Moreno',
      partner: '@gmessages_sal:x',
    );
    addFakeBridge(salGm, bot: '@gmessagesbot:x', network: 'Google Messages');
    salGm.setMessages(
      const ['running late', 'no worries'],
      partner: '@gmessages_sal:x',
      end: now.subtract(const Duration(days: 1)),
    );
    final pat = addFakeChat(
      client,
      '!pat-gm:x',
      'Pat Okafor',
      partner: '@gmessages_pat:x',
    );
    addFakeBridge(pat, bot: '@gmessagesbot:x', network: 'Google Messages');
    pat.setMessages(
      const ['thanks for the ride'],
      partner: '@gmessages_pat:x',
      end: now.subtract(const Duration(days: 3)),
    );
    for (final (bridge, name, children) in [
      ('imessage', 'iMessage', ['!sal-im:x']),
      ('gmessages', 'Google Messages', ['!sal-gm:x', '!pat-gm:x']),
      ('telegram', 'Telegram', <String>[]),
    ]) {
      addFakeSpace(client, '!sp-$bridge:x', name, children).setState(
        StrippedStateEvent(
          type: EventTypes.RoomAvatar,
          content: {'url': 'mxc://x/$bridge'},
          senderId: '@${bridge}bot:x',
          stateKey: '',
        ),
      );
    }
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
    WidgetTester tester, {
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
    final prefs = await SharedPreferences.getInstance();
    final page = NewPrivateChat(deeplink: null, delivery: _Delivery());
    final router = GoRouter(
      initialLocation: '/rooms/newprivatechat',
      routes: [
        GoRoute(
          path: '/rooms',
          builder: (_, _) => const Scaffold(body: Text('chat list')),
          routes: [
            GoRoute(
              path: 'newprivatechat',
              builder: (_, _) => desktop
                  ? TwoColumnLayout(
                      mainView: const ChatList(
                        activeChat: null,
                        displayNavigationRail: true,
                      ),
                      sideView: page,
                    )
                  : page,
            ),
            GoRoute(
              path: ':roomid',
              builder: (_, state) => Scaffold(
                body: Text('chat ${state.pathParameters['roomid']}'),
              ),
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
    final name = '${desktop ? 'desktop' : 'phone'}_${brightness.name}';
    final toField = find.byKey(const ValueKey('compose-to'));

    Future<void> shot(String step) async {
      await settle(tester);
      final boundary = tester.renderObject<RenderRepaintBoundary>(
        find.byKey(const ValueKey('shot')),
      );
      await tester.runAsync(() async {
        final image = await boundary.toImage(pixelRatio: dpr);
        final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
        File(
          '${out.path}/${name}_$step.png',
        ).writeAsBytesSync(bytes!.buffer.asUint8List());
        image.dispose();
      });
    }

    Future<void> type(String text) async {
      await tester.enterText(toField, text);
      await tester.pump(const Duration(milliseconds: 600));
      await settle(tester);
    }

    await type('224 555');
    await shot('list');
    final pill = find.byKey(const ValueKey('network-pill-$_sal'));
    if (pill.evaluate().isNotEmpty) {
      await tester.tap(pill);
    } else {
      await tester.tap(find.text('Sal Moreno').last);
    }
    await shot('open');
    if (pill.evaluate().isNotEmpty) {
      // Closes the menu.
      await tester.tapAt(Offset.zero);
      await settle(tester);
      // Pat's pill has nothing else to offer and does not open.
      final single = find.byKey(const ValueKey('network-pill-$_pat'));
      if (single.evaluate().isNotEmpty) {
        await tester.tap(single, warnIfMissed: false);
        await shot('open_single');
        if (find
            .byWidgetPredicate((widget) => widget is PopupMenuItem)
            .evaluate()
            .isNotEmpty) {
          await tester.tapAt(Offset.zero);
          await settle(tester);
        }
      }
    } else {
      await tester.tap(find.byTooltip('Remove').first);
      await settle(tester);
    }
    await type('(224) 555-0100');
    await shot('nomatch');
    // Robin: Google Messages, and iMessage failed to answer.
    final failed = find.byKey(const ValueKey('network-pill-$_robin'));
    await type('(312) 555-0188');
    if (failed.evaluate().isNotEmpty) {
      await tester.tap(failed);
      await shot('open_failed');
      await tester.tapAt(Offset.zero);
      await settle(tester);
    }
    // Dana's lookup gives up, so no request timer outlives the test.
    await tester.pump(const Duration(seconds: 21));
    debugDisableShadows = true;
    debugDefaultTargetPlatformOverride = null;
  }

  for (final desktop in [false, true]) {
    for (final brightness in Brightness.values) {
      testWidgets(
        'New chat network pill, ${desktop ? 'desktop' : 'phone'} '
        '${brightness.name}',
        (tester) => render(tester, desktop: desktop, brightness: brightness),
      );
    }
  }
}
