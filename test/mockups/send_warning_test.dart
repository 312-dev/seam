// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

// ignore_for_file: depend_on_referenced_packages

// Renders the send warnings and their setting as built, on the real pages
// and theme, to build/send_warning/:
//
//   <size>_<brightness>_network.png   Sal on iMessage and Google Messages,
//                                     merged; Google Messages is the
//                                     default, Sal last wrote on iMessage,
//                                     and send was pressed
//   <size>_<brightness>_address.png   Sal's iMessage chat, the bridge's
//                                     handles saying Sal wrote to the
//                                     phone number and the reply would
//                                     come from the email, last used on
//                                     the user's Mac
//   <size>_<brightness>_settings.png  Settings > Chat, scrolled to Sending
//
// <size> is phone (412x900) or desktop (1100x800, the two-column layout on
// Windows).
//
//   flutter test test/mockups/send_warning_test.dart

import 'dart:io';
import 'dart:ui' as ui;

import 'package:fluffychat/config/setting_keys.dart';
import 'package:fluffychat/config/themes.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pages/chat/chat.dart';
import 'package:fluffychat/pages/chat_list/chat_list.dart';
import 'package:fluffychat/pages/settings_chat/settings_chat.dart';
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

const _imGhost = '@imessage_tel=3a+14045550142:x';
const _gmGhost = '@gmessages_tel=3a+14045550142:x';

/// A client that serves the network logos by media ID, so the spaces'
/// avatars load as they do in the app. Anything else is not found.
class _Client extends OnlineStatusClient {
  _Client(super.clientName, {required super.database});

  @override
  bool isLogged() => true;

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
  late FakeChatListRoom imessage;
  final out = Directory('build/send_warning');

  setUpAll(() async {
    await loadAppFonts();
    out.createSync(recursive: true);
  });

  setUp(() async {
    client = await setUpFakeChatList(
      'send warning mockup',
      create: (name, database) => _Client(name, database: database),
    );
    // Typing would tell a server the fake client has none of.
    await AppSettings.sendTypingNotifications.setItem(false);
    client.serve({
      'imessage': _logo(img.ColorRgb8(0x34, 0xC7, 0x59)),
      'gmessages': _logo(img.ColorRgb8(0x1A, 0x73, 0xE8)),
    });
    final now = DateTime.now();
    imessage = addFakeChat(client, '!sal-im:x', 'Sal', partner: _imGhost);
    addFakeBridge(imessage, bot: '@imessagebot:x', network: 'iMessage');
    final gmessages = addFakeChat(
      client,
      '!sal-gm:x',
      'Sal',
      partner: _gmGhost,
    );
    addFakeBridge(
      gmessages,
      bot: '@gmessagesbot:x',
      network: 'Google Messages',
    );
    for (final (id, name, media, children) in [
      ('!sp-im:x', 'iMessage', 'imessage', ['!sal-im:x']),
      ('!sp-gm:x', 'Google Messages', 'gmessages', ['!sal-gm:x']),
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
    // The user asked on Google Messages; Sal answered on iMessage.
    gmessages.setMessages(
      const ['hey! long week', 'Want to grab lunch Friday?'],
      partner: _gmGhost,
      end: now.subtract(const Duration(hours: 2, minutes: 10)),
    );
    imessage.setMessages(
      const ['Yes! Where?'],
      partner: _imGhost,
      end: now.subtract(const Duration(hours: 2)),
    );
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
    String step, {
    required bool desktop,
    required Brightness brightness,
    required Widget page,
    String? activeChat,
    String? typed,
    Finder? scrollTo,
  }) async {
    if (desktop) debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    final size = desktop ? const Size(1100, 800) : const Size(412, 900);
    const dpr = 2.0;
    tester.view.physicalSize = size * dpr;
    tester.view.devicePixelRatio = dpr;
    addTearDown(tester.view.reset);
    // Real shadows: tests otherwise draw each one as a black outline. Put
    // back before the test ends, which checks it.
    debugDisableShadows = false;
    final prefs = await SharedPreferences.getInstance();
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
                        activeChat: activeChat,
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
    if (scrollTo != null) {
      await tester.runAsync(
        () =>
            Scrollable.ensureVisible(tester.element(scrollTo), alignment: 0.2),
      );
      await settle(tester);
    }
    if (typed != null) {
      await tester.enterText(find.byKey(const Key('chat_input_field')), typed);
      await settle(tester);
      await tester.tap(find.byKey(const Key('send_button')));
      await settle(tester);
    }
    await settle(tester);
    final boundary = tester.renderObject<RenderRepaintBoundary>(
      find.byKey(const ValueKey('shot')),
    );
    final name = '${desktop ? 'desktop' : 'phone'}_${brightness.name}_$step';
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

  for (final desktop in [false, true]) {
    for (final brightness in Brightness.values) {
      final label = '${desktop ? 'desktop' : 'phone'} ${brightness.name}';

      testWidgets('network warning, $label', (tester) async {
        setMergedContacts(client, {
          'c_1': {
            'rooms': ['!sal-im:x', '!sal-gm:x'],
            'send_via': '!sal-gm:x',
            'updated': 1,
          },
        });
        await render(
          tester,
          'network',
          desktop: desktop,
          brightness: brightness,
          page: const ChatPage(roomId: '!sal-im:x', contactId: 'c_1'),
          activeChat: 'contact:c_1',
          typed: 'How about Revival Food Hall',
        );
      });

      testWidgets('address warning, $label', (tester) async {
        imessage.setMessages(
          const ['Running 10 min late'],
          partner: _imGhost,
          end: DateTime.now().subtract(const Duration(minutes: 5)),
        );
        imessage.setState(
          StrippedStateEvent(
            type: handlesStateType,
            content: {
              'version': 1,
              'service': 'iMessage',
              'send_from': 'mailto:gray@example.com',
              'reason': 'chosen',
              'chosen_by': 'apple_device',
              'addressed': 'tel:+14045550112',
              'their_address': 'tel:+14045550142',
              'available': ['tel:+14045550112', 'mailto:gray@example.com'],
              'changeable': true,
            },
            senderId: '@imessagebot:x',
            stateKey: handlesStateKey,
          ),
        );
        await render(
          tester,
          'address',
          desktop: desktop,
          brightness: brightness,
          page: const ChatPage(roomId: '!sal-im:x'),
          activeChat: '!sal-im:x',
          typed: 'No worries',
        );
      });

      testWidgets('settings, $label', (tester) async {
        await render(
          tester,
          'settings',
          desktop: desktop,
          brightness: brightness,
          page: const SettingsChat(),
          scrollTo: find.byKey(const ValueKey('warn-before-sending-elsewhere')),
        );
      });
    }
  }
}
