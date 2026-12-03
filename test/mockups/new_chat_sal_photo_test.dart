// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

// ignore_for_file: depend_on_referenced_packages, implementation_imports

// Renders New chat's one row for Sal (his Google Messages chat, the
// bridge's contact entry and his address book entry, joined), on the real
// page and theme, to build/new_chat_sal_photo/:
//
//   phone_<brightness>_photo.png    his address book has a photo of him
//   phone_<brightness>_nophoto.png  it has none: his Google Messages
//                                   picture (a blue-grey stand-in)
//
//   flutter test test/mockups/new_chat_sal_photo_test.dart

import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:fluffychat/config/setting_keys.dart';
import 'package:fluffychat/config/themes.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pages/new_private_chat/new_private_chat.dart';
import 'package:fluffychat/utils/merged_contacts/person_photo.dart';
import 'package:fluffychat/utils/message_effects.dart';
import 'package:fluffychat/utils/new_chat/new_chat_people.dart';
import 'package:fluffychat/utils/new_chat/new_group.dart';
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
const _number = '+12245550142';
const _chatGhost = '@gmessages_4.2496:x';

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

/// A stand-in portrait: a head and shoulders on [background].
Uint8List _portrait([img.Color? background]) {
  final image = img.Image(width: 96, height: 96);
  img.fill(image, color: background ?? img.ColorRgb8(0xE8, 0xB0, 0x7A));
  final shirt = img.ColorRgb8(0x2F, 0x4F, 0x6F);
  final skin = img.ColorRgb8(0xC6, 0x8B, 0x63);
  img.fillCircle(image, x: 48, y: 104, radius: 40, color: shirt);
  img.fillCircle(image, x: 48, y: 40, radius: 20, color: skin);
  return img.encodeJpg(image);
}

class _Client extends OnlineStatusClient {
  _Client(super.clientName, {required super.database});

  @override
  bool isLogged() => true;

  void serve() {
    homeserver = Uri.parse('https://x.example');
    accessToken = 'token';
    final logos = {
      'imessage': _logo(img.ColorRgb8(0x34, 0xC7, 0x59)),
      'gmessages': _logo(img.ColorRgb8(0x1A, 0x73, 0xE8)),
      // Sal's picture on Google Messages.
      'sal-gm': _portrait(img.ColorRgb8(0x8F, 0xA8, 0xC8)),
    };
    httpClient = MockClient((request) async {
      final path = request.url.path;
      if (path.endsWith('/versions')) {
        return _json(200, {
          'versions': ['v1.11'],
        });
      }
      if (path == '/_matrix/client/v3/user_directory/search') {
        return _json(200, {'limited': false, 'results': []});
      }
      for (final MapEntry(:key, :value) in logos.entries) {
        if (path.endsWith('/x/$key')) return http.Response.bytes(value, 200);
      }
      if (!path.startsWith('$_proxy/')) {
        return _json(404, {'errcode': 'M_NOT_FOUND'});
      }
      final segments = path.substring(_proxy.length + 1).split('/');
      final bridge = segments.first;
      final endpoint = segments.skip(2).map(Uri.decodeComponent).join('/');
      if (bridge != 'imessage' && bridge != 'gmessages') {
        return _json(502, {'errcode': 'M_UNKNOWN'});
      }
      switch (endpoint) {
        case 'whoami':
          return _json(200, {
            'network': {
              'displayname': bridge == 'imessage'
                  ? 'iMessage'
                  : 'Google Messages',
              'network_id': bridge,
            },
            'bridge_bot': '@${bridge}bot:x',
            'logins': [
              {'id': 'login-$bridge', 'space_room': '!sp-$bridge:x'},
            ],
          });
        case 'capabilities':
          return _json(200, {
            'resolve_identifier': {'create_dm': true, 'lookup_phone': true},
          });
        case 'contacts':
          return bridge == 'gmessages'
              ? _json(200, {
                  'contacts': [
                    {
                      'id': '4.1710',
                      'name': 'Sal Moreno',
                      'identifiers': ['tel:2245550142'],
                      'mxid': '@gmessages_4.1710:x',
                    },
                  ],
                })
              : _json(404, {'errcode': 'M_UNRECOGNIZED'});
      }
      if (endpoint == 'resolve_identifier/$_number' && bridge == 'imessage') {
        return _json(200, {'id': 'tel:$_number'});
      }
      return _json(404, {'errcode': 'M_NOT_FOUND'});
    });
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
  final out = Directory('build/new_chat_sal_photo');
  late Directory photos;

  setUpAll(() async {
    await loadAppFonts();
    out.createSync(recursive: true);
  });

  setUp(() async {
    client = await setUpFakeChatList(
      'sal photo mockup',
      create: (name, database) => _Client(name, database: database),
    );
    client.serve();
    photos = Directory.systemTemp.createTempSync('address_book_photos');
    AddressBookPhotos.debugDirectory = photos;
    AddressBookPhotos.debugReset();
    final chat = addFakeChat(
      client,
      '!sal-gm:x',
      'Sal Moreno',
      partner: _chatGhost,
    );
    addFakeBridge(chat, bot: '@gmessagesbot:x', network: 'Google Messages');
    chat.setMessages(
      const ['running late', 'no worries'],
      partner: _chatGhost,
      end: DateTime.now().subtract(const Duration(hours: 3)),
    );
    chat.setState(
      StrippedStateEvent(
        type: EventTypes.RoomAvatar,
        content: {'url': 'mxc://x/sal-gm'},
        senderId: '@gmessagesbot:x',
        stateKey: '',
      ),
    );
    for (final (bridge, name, children) in [
      ('imessage', 'iMessage', <String>[]),
      ('gmessages', 'Google Messages', [chat.id]),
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
    await AppSettings.store.setString(
      'chat.fluffy.merged_contacts.profile.$_chatGhost',
      jsonEncode({
        'fetched': DateTime.now().millisecondsSinceEpoch,
        'value': ['tel:$_number'],
      }),
    );
  });

  tearDown(() {
    AddressBookPhotos.debugDirectory = null;
    AddressBookPhotos.debugReset();
    photos.deleteSync(recursive: true);
    tearDownFakeChatList(client);
  });

  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 8; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)),
      );
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  for (final brightness in Brightness.values) {
    for (final withPhoto in [true, false]) {
      testWidgets(
        'Sal\'s row, ${brightness.name}, ${withPhoto ? 'photo' : 'no photo'}',
        (tester) async {
          if (withPhoto) {
            await tester.runAsync(
              () => AddressBookPhotos.keep({_number: _portrait()}),
            );
          }
          const dpr = 2.0;
          tester.view.physicalSize = const Size(412, 420) * dpr;
          tester.view.devicePixelRatio = dpr;
          addTearDown(tester.view.reset);
          final prefs = await SharedPreferences.getInstance();
          final router = GoRouter(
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
          tester
              .state<NewPrivateChatController>(find.byType(NewPrivateChat))
              .sources
            ..phoneBook = const [
              PhoneBookEntry(name: 'Sal Moreno', phones: ['(224) 555-0142']),
            ]
            ..onChanged();
          await tester.enterText(
            find.byKey(const ValueKey('compose-to')),
            'sal',
          );
          await tester.pump(const Duration(milliseconds: 600));
          await settle(tester);
          await settle(tester);
          final boundary = tester.renderObject<RenderRepaintBoundary>(
            find.byKey(const ValueKey('shot')),
          );
          await tester.runAsync(() async {
            final image = await boundary.toImage(pixelRatio: dpr);
            final bytes = await image.toByteData(
              format: ui.ImageByteFormat.png,
            );
            File(
              '${out.path}/phone_${brightness.name}_'
              '${withPhoto ? 'photo' : 'nophoto'}.png',
            ).writeAsBytesSync(bytes!.buffer.asUint8List());
            image.dispose();
          });
        },
      );
    }
  }
}
