// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

// ignore_for_file: depend_on_referenced_packages, implementation_imports

// Renders the share sheet as built (ShareSheetPage over the app that
// shared) at phone size, to compare with the mockup, to
// build/share_sheet_built/<frame>.png and sheet.png:
//
//   A  dark, a link sent with Direct Share to Mia Chen: her chat as the
//      chat page shows it, a long history
//   B  dark, a link, nobody in the To field
//   C  dark, after sending: the confirmation over the app that shared
//   D  light, as A
//   E  dark, a photo
//   F  dark, "ja" typed: New chat's suggestions
//   G  dark, Jordan added from the suggestions after Mia: a new group
//   H  dark, Squad Goals (an iMessage group) sent with Direct Share
//   I  dark, as A with the keyboard down
//
// and the dialog the share sheet is on Windows, over Seam's main window at
// 1280 by 800, to build/share_sheet_built/W1.png and W2.png:
//
//   W1 dark, a link from the Windows share sheet, nobody in the To field
//   W2 dark, as W1 with Mia Chen picked: her chat as the chat page shows it
//
// and the same dialog on a Mac, where the share extension hands the share
// to the chat list (macos/Runner/ShareIntake.swift), over the real chat
// list at 1280 by 800, to build/share_sheet_built/mac-<frame>.png and the
// four together in mac.png:
//
//   mac-A  dark, a link, nobody in the To field
//   mac-B  dark, Mia Chen picked from the recent chats: her chat page
//   mac-C  dark, after sending: the confirmation
//   mac-D  light, as mac-A
//
//   flutter test test/mockups/share_sheet_built_test.dart
//
// The page behind the sheet is build/share_sheet/host.png when there is
// one (see share_sheet_test.dart), else white.

import 'dart:io';
import 'dart:math';
import 'dart:ui' as ui;

import 'package:fluffychat/config/themes.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pages/chat_list/chat_list.dart';
import 'package:fluffychat/pages/share_sheet/share_sheet_page.dart';
import 'package:fluffychat/utils/bridge_provisioning.dart';
import 'package:fluffychat/utils/message_effects.dart';
import 'package:fluffychat/utils/new_chat/new_chat_people.dart';
import 'package:fluffychat/utils/new_chat/new_chat_search.dart';
import 'package:fluffychat/utils/new_chat/new_group.dart';
import 'package:fluffychat/utils/share_items.dart';
import 'package:fluffychat/utils/share_sheet.dart';
import 'package:fluffychat/widgets/matrix.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:image/image.dart' as img;
import 'package:material_ui/material_ui.dart';
import 'package:matrix/matrix.dart';
import 'package:provider/provider.dart';
import 'package:receive_sharing_intent/receive_sharing_intent.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../pages/chat_list/chat_list_fakes.dart';

const _width = 412.0;
const _height = 915.0;
const _dpr = 2.625;
const _keyboard = 300.0;
const _link = 'https://chicago.eater.com/ramen';

/// A long chat, newest first.
const _longChat = [
  'Ok booking for 7:30',
  'Wait does Kizuki take reservations?',
  'Kizuki on Clark is the one',
  'Ramen? It is freezing out',
  'What are we doing for dinner',
  'Lol same',
  'I left my umbrella at your place',
  'Tell her I said hi',
  'Mom called again',
  'No rush',
  'Can you send me the photos from Saturday',
  'Ha it was great',
  'Thanks for coming last night',
  'On my way',
  'Running 10 late',
  'Yes!',
  'Still on for Saturday?',
  'Sounds good',
  'Lmk when you land',
  'Boarding now',
  'Safe flight',
  'Leaving for the airport',
  'Did you pack the charger',
  'Morning!',
];

/// A short chat, newest first.
const _shortChat = ['Love that', 'Pics from the hike', 'Who is in for Sunday?'];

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

/// A warm photo-like gradient.
Uint8List _photo() {
  final image = img.Image(width: 600, height: 315);
  for (var y = 0; y < image.height; y++) {
    for (var x = 0; x < image.width; x++) {
      final t = (x / image.width + y / image.height) / 2;
      final glow = max(
        0.0,
        1 - (Point(x, y).distanceTo(const Point(190, 100)) / 350),
      );
      image.setPixelRgb(
        x,
        y,
        (206 - 120 * t + 30 * glow).clamp(0, 255).toInt(),
        (140 - 100 * t + 20 * glow).clamp(0, 255).toInt(),
        (90 - 70 * t + 10 * glow).clamp(0, 255).toInt(),
      );
    }
  }
  return img.encodePng(image);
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

/// The chat list's fake client, logged in so pictures load, with a server
/// that serves [media] by media ID and answers the few other requests New
/// chat makes.
class _Client extends FakeChatListClient {
  final Map<String, Uint8List> media;

  _Client(super.clientName, {required super.database, required this.media}) {
    homeserver = Uri.parse('https://x.example');
  }

  @override
  bool isLogged() => true;

  @override
  http.Client get httpClient => MockClient((request) async {
    final path = request.url.path;
    http.Response json(String body) =>
        http.Response(body, 200, headers: {'content-type': 'application/json'});
    if (path.endsWith('/versions')) return json('{"versions":["v1.11"]}');
    if (path.endsWith('/user_directory/search')) {
      return json('{"results":[],"limited":false}');
    }
    for (final entry in media.entries) {
      if (path.endsWith('/x/${entry.key}')) {
        return http.Response.bytes(entry.value, 200);
      }
    }
    return http.Response('{"errcode":"M_NOT_FOUND"}', 404);
  });
}

/// The bridges New chat asks, with their contacts, and a send that only
/// notes what went.
class _Delivery extends NewChatDelivery {
  @override
  Future<void> loadSources(Client client, NewChatSources sources) async {
    sources.bridges = const [_imessage, _gmessages, _xbox];
    sources.bridgeContacts = [
      const BridgeContactInput(
        _gmessages,
        BridgeUser(
          id: 'g-jamie',
          name: 'Jamie Ortiz',
          identifiers: ['tel:+14045550142'],
        ),
      ),
      const BridgeContactInput(
        _xbox,
        BridgeUser(id: 'x-jax', name: 'JaxRunner', mxid: '@xbox_jax:x'),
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
  ) async => bridge.name == 'xbox'
      ? null
      : BridgeUser(
          id: identifier,
          mxid: identifier.startsWith('@') ? identifier : null,
        );

  @override
  Future<void> sendShare(
    BuildContext context,
    Room room,
    SharePayload payload, {
    MessageEffect? effect,
    void Function()? onSending,
  }) async => onSending?.call();
}

/// Seam's main window, empty, with the share sheet presented over it once
/// it shows.
class _DesktopHost extends StatefulWidget {
  final SharedDraft share;
  final String? target;

  const _DesktopHost({required this.share, this.target});

  @override
  State<_DesktopHost> createState() => _DesktopHostState();
}

class _DesktopHostState extends State<_DesktopHost> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback(
      (_) => ShareSheetPage.present(
        context,
        widget.share,
        delivery: _Delivery(),
        target: widget.target,
      ),
    );
  }

  @override
  Widget build(BuildContext context) => const Scaffold();
}

class _Matrix extends FakeMatrix {
  _Matrix(super.fakeClient, super.prefs);

  @override
  bool get isMultiAccount => false;
}

/// The system keyboard below the sheet, as plain keys.
class _Keyboard extends StatelessWidget {
  final Brightness brightness;

  const _Keyboard(this.brightness);

  @override
  Widget build(BuildContext context) {
    final dark = brightness == Brightness.dark;
    final key = dark ? const Color(0xFF3C3F44) : Colors.white;
    Widget row(int keys, {double inset = 0}) => Padding(
      padding: EdgeInsets.symmetric(horizontal: 6 + inset),
      child: Row(
        children: [
          for (var i = 0; i < keys; i++)
            Expanded(
              child: Container(
                height: 46,
                margin: const EdgeInsets.all(3),
                decoration: BoxDecoration(
                  color: key,
                  borderRadius: BorderRadius.circular(6),
                ),
              ),
            ),
        ],
      ),
    );
    return Container(
      height: _keyboard,
      color: dark ? const Color(0xFF1F2024) : const Color(0xFFE8EAED),
      padding: const EdgeInsets.only(top: 12),
      child: Column(children: [row(10), row(9, inset: 16), row(9), row(5)]),
    );
  }
}

void main() {
  late _Client client;
  final out = Directory('build/share_sheet_built');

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
    expect(icons.existsSync(), isTrue, reason: icons.path);
    final iconLoader = FontLoader('MaterialIcons')
      ..addFont(Future.value(ByteData.sublistView(icons.readAsBytesSync())));
    await iconLoader.load();
    out.createSync(recursive: true);
  });

  setUp(() async {
    client = await setUpFakeChatList(
      'share sheet built',
      create: (name, database) => _Client(
        name,
        database: database,
        media: {
          'imessage': _logo(img.ColorRgb8(0x34, 0xC7, 0x59)),
          'gmessages': _logo(img.ColorRgb8(0x1A, 0x73, 0xE8)),
          'xbox': _logo(img.ColorRgb8(0x10, 0x7C, 0x10)),
          'ramen': _photo(),
        },
      ),
    );
    Room space(String id, String name, String bot, String mediaId) {
      final room = Room(id: id, client: client);
      for (final (type, content) in [
        (EventTypes.RoomCreate, {'type': RoomCreationTypes.mSpace}),
        (EventTypes.RoomName, {'name': name}),
        (EventTypes.RoomAvatar, {'url': 'mxc://x/$mediaId'}),
      ]) {
        room.setState(
          StrippedStateEvent(
            type: type,
            content: content,
            senderId: bot,
            stateKey: '',
          ),
        );
      }
      client.rooms.add(room);
      return room;
    }

    final spaces = {
      'imessage': space(
        '!im-space:x',
        'iMessage',
        '@imessagebot:x',
        'imessage',
      ),
      'gmessages': space(
        '!gm-space:x',
        'Google Messages',
        '@gmessagesbot:x',
        'gmessages',
      ),
    };
    final now = DateTime.now();
    for (final (i, (id, name, network, partner)) in [
      ('!mia:x', 'Mia Chen', 'imessage', '@imessage_mia:x'),
      ('!squad:x', 'Squad Goals', 'imessage', null),
      ('!jordan:x', 'Jordan Lee', 'imessage', '@imessage_jordan:x'),
      ('!sam:x', 'Sam Rivera', 'gmessages', '@gmessages_sam:x'),
      ('!family:x', 'Family', 'imessage', null),
      ('!payton:x', 'Payton Hill', 'gmessages', '@gmessages_payton:x'),
      ('!jason:x', 'Jason Park', 'imessage', '@imessage_jason:x'),
    ].indexed) {
      final room = addFakeChat(
        client,
        id,
        name,
        partner: partner,
        lastMessageTime: now.subtract(Duration(hours: i)),
      );
      // Its history, as the chat page loads it; nothing is really sent.
      room
        ..setMessages(
          (id == '!mia:x' ? _longChat : _shortChat).reversed.toList(),
          partner: partner ?? '@imessage_jordan:x',
          end: now.subtract(Duration(hours: i)),
        )
        ..recordTexts = true;
      addFakeBridge(
        room,
        bot: network == 'imessage' ? '@imessagebot:x' : '@gmessagesbot:x',
        network: network == 'imessage' ? 'iMessage' : 'Google Messages',
      );
      spaces[network]!.setState(
        StrippedStateEvent(
          type: EventTypes.SpaceChild,
          content: {
            'via': ['x'],
          },
          senderId: '@me:x',
          stateKey: id,
        ),
      );
      if (partner == null) {
        for (final member in [
          '@imessage_mia:x',
          '@imessage_jordan:x',
          '@imessage_dad:x',
          '@me:x',
        ]) {
          room.setState(
            StrippedStateEvent(
              type: EventTypes.RoomMember,
              content: {'membership': 'join', 'displayname': member},
              senderId: member,
              stateKey: member,
            ),
          );
        }
      }
    }
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('chat.fluffy.fluffychat/share_sheet'),
          (_) async => null,
        );
    // The chat page keeps the screen on while it is open.
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMessageHandler(
          'dev.flutter.pigeon.wakelock_plus_platform_interface.WakelockPlusApi.toggle',
          (_) async =>
              const StandardMessageCodec().encodeMessage(<Object?>[null]),
        );
  });

  tearDown(() {
    ShareSheet.target = null;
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

  Future<void> render(
    WidgetTester tester,
    String name, {
    Brightness brightness = Brightness.dark,
    List<SharedMediaFile>? shared,
    String? target = '!mia:x',
    bool keyboard = true,
    Future<void> Function()? then,
  }) async {
    tester.view.physicalSize = const Size(_width * _dpr, _height * _dpr);
    tester.view.devicePixelRatio = _dpr;
    if (keyboard) {
      tester.view.viewInsets = const FakeViewPadding(bottom: _keyboard * _dpr);
    }
    addTearDown(tester.view.reset);
    // Real shadows: tests otherwise draw each one as a black outline. Put
    // back before the test ends, which checks it.
    debugDisableShadows = false;
    ReceiveSharingIntent.setMockValues(
      initialMedia:
          shared ?? [SharedMediaFile(path: _link, type: SharedMediaType.url)],
      mediaStream: const Stream.empty(),
    );
    ShareSheet.target = target;
    final prefs = await SharedPreferences.getInstance();
    final hostFile = File('build/share_sheet/host.png');
    final host = hostFile.existsSync()
        ? MemoryImage(hostFile.readAsBytesSync())
        : null;
    await tester.pumpWidget(
      RepaintBoundary(
        key: const ValueKey('shot'),
        child: Provider<MatrixState>.value(
          value: _Matrix(client, prefs),
          child: MaterialApp(
            debugShowCheckedModeBanner: false,
            localizationsDelegates: L10n.localizationsDelegates,
            supportedLocales: L10n.supportedLocales,
            builder: (context, child) => Theme(
              data: FluffyThemes.buildTheme(context, brightness),
              // The app that shared, behind the share sheet's window, and
              // the system keyboard over it.
              child: Stack(
                fit: StackFit.expand,
                children: [
                  const ColoredBox(color: Colors.white),
                  if (host != null)
                    Image(
                      image: host,
                      fit: BoxFit.fitWidth,
                      alignment: Alignment.topCenter,
                    ),
                  child!,
                  if (keyboard)
                    Positioned(
                      left: 0,
                      right: 0,
                      bottom: 0,
                      child: _Keyboard(brightness),
                    ),
                ],
              ),
            ),
            home: ShareSheetPage(delivery: _Delivery()),
          ),
        ),
      ),
    );
    if (host != null) {
      await tester.runAsync(
        () => precacheImage(
          host,
          tester.element(find.byKey(const ValueKey('shot'))),
        ),
      );
    }
    await settle(tester);
    await settle(tester);
    await then?.call();
    await settle(tester);
    final boundary = tester.renderObject<RenderRepaintBoundary>(
      find.byKey(const ValueKey('shot')),
    );
    await tester.runAsync(() async {
      final image = await boundary.toImage(pixelRatio: _dpr);
      final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
      File(
        '${out.path}/$name.png',
      ).writeAsBytesSync(bytes!.buffer.asUint8List());
      image.dispose();
    });
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 11));
    debugDisableShadows = true;
  }

  testWidgets('A', (tester) => render(tester, 'A'));
  testWidgets('B', (tester) => render(tester, 'B', target: null));
  testWidgets(
    'C',
    (tester) => render(
      tester,
      'C',
      keyboard: false,
      then: () async {
        await tester.tap(find.byKey(const Key('send_button')));
        await settle(tester);
      },
    ),
  );
  testWidgets(
    'D',
    (tester) => render(tester, 'D', brightness: Brightness.light),
  );
  testWidgets('E', (tester) async {
    final file = File('${out.path}/ramen.png')..writeAsBytesSync(_photo());
    await render(
      tester,
      'E',
      shared: [
        SharedMediaFile(
          path: file.absolute.path,
          type: SharedMediaType.image,
          mimeType: 'image/png',
        ),
      ],
    );
  });
  testWidgets(
    'F',
    (tester) => render(
      tester,
      'F',
      target: null,
      then: () async {
        await tester.enterText(find.byKey(const ValueKey('compose-to')), 'ja');
        await tester.pump(const Duration(milliseconds: 700));
      },
    ),
  );
  testWidgets(
    'G',
    (tester) => render(
      tester,
      'G',
      then: () async {
        await tester.enterText(find.byKey(const ValueKey('compose-to')), 'jor');
        await tester.pump(const Duration(milliseconds: 700));
        await settle(tester);
        await tester.tap(
          find
              .descendant(
                of: find.byKey(const ValueKey('share-sheet-suggestions')),
                matching: find.text('Jordan Lee', findRichText: true),
              )
              .first,
        );
        await settle(tester);
      },
    ),
  );
  testWidgets('H', (tester) => render(tester, 'H', target: '!squad:x'));
  testWidgets('I', (tester) => render(tester, 'I', keyboard: false));

  /// The share sheet as a desktop shows it: a dialog over the main window,
  /// [target] in its To field.
  Future<void> renderDesktop(
    WidgetTester tester,
    String name, {
    String? target,
  }) async {
    const window = Size(1280, 800);
    const dpr = 1.5;
    tester.view.physicalSize = window * dpr;
    tester.view.devicePixelRatio = dpr;
    addTearDown(tester.view.reset);
    debugDisableShadows = false;
    final prefs = await SharedPreferences.getInstance();
    await tester.pumpWidget(
      RepaintBoundary(
        key: const ValueKey('shot'),
        child: Provider<MatrixState>.value(
          value: _Matrix(client, prefs),
          child: MaterialApp(
            debugShowCheckedModeBanner: false,
            localizationsDelegates: L10n.localizationsDelegates,
            supportedLocales: L10n.supportedLocales,
            builder: (context, child) => Theme(
              data: FluffyThemes.buildTheme(context, Brightness.dark),
              child: child!,
            ),
            home: _DesktopHost(
              share: SharedDraft([TextShareItem(_link)], fromShareIntent: true),
              target: target,
            ),
          ),
        ),
      ),
    );
    await settle(tester);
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
  }

  final windows = TargetPlatformVariant.only(TargetPlatform.windows);
  testWidgets('W1', (tester) => renderDesktop(tester, 'W1'), variant: windows);
  testWidgets(
    'W2',
    (tester) => renderDesktop(tester, 'W2', target: '!mia:x'),
    variant: windows,
  );

  /// The Mac's main window, 1280 by 800, as the share intake hands it
  /// [shared]: the real chat list beside an empty chat pane, and over it
  /// the share sheet as a dialog. [then] runs before the picture is taken.
  Future<void> renderMac(
    WidgetTester tester,
    String name, {
    Brightness brightness = Brightness.dark,
    List<SharedMediaFile>? shared,
    Future<void> Function()? then,
  }) async {
    const dpr = 1.5;
    tester.view.physicalSize = const Size(1280, 800) * dpr;
    tester.view.devicePixelRatio = dpr;
    addTearDown(tester.view.reset);
    debugDisableShadows = false;
    ShareSheetPage.debugReceivesFromExtension = true;
    ReceiveSharingIntent.setMockValues(
      initialMedia:
          shared ?? [SharedMediaFile(path: _link, type: SharedMediaType.url)],
      mediaStream: const Stream.empty(),
    );
    final prefs = await SharedPreferences.getInstance();
    await tester.pumpWidget(
      RepaintBoundary(
        key: const ValueKey('shot'),
        child: Provider<MatrixState>.value(
          value: _Matrix(client, prefs),
          child: MaterialApp.router(
            debugShowCheckedModeBanner: false,
            localizationsDelegates: L10n.localizationsDelegates,
            supportedLocales: L10n.supportedLocales,
            builder: (context, child) => Theme(
              data: FluffyThemes.buildTheme(context, brightness),
              child: child!,
            ),
            routerConfig: GoRouter(
              initialLocation: '/rooms',
              routes: [
                GoRoute(
                  path: '/rooms',
                  builder: (context, _) => Scaffold(
                    body: Row(
                      children: [
                        const SizedBox(
                          width: FluffyThemes.columnWidth,
                          child: ChatList(activeChat: null),
                        ),
                        const VerticalDivider(width: 1),
                        Expanded(
                          child: ColoredBox(
                            color: Theme.of(context).colorScheme.surface,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
    await settle(tester);
    await settle(tester);
    await then?.call();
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
    await finishFakeChatList(tester, client);
    await tester.pump(const Duration(seconds: 11));
    ShareSheetPage.debugReceivesFromExtension = null;
    debugDisableShadows = true;
  }

  final mac = TargetPlatformVariant.only(TargetPlatform.macOS);
  testWidgets('mac-A', (tester) => renderMac(tester, 'mac-A'), variant: mac);
  testWidgets(
    'mac-B',
    (tester) => renderMac(
      tester,
      'mac-B',
      then: () async {
        await tester.tap(
          find.descendant(
            of: find.byKey(const ValueKey('share-sheet-recent')),
            matching: find.text('Mia Chen'),
          ),
        );
        await settle(tester);
      },
    ),
    variant: mac,
  );
  testWidgets(
    'mac-C',
    (tester) => renderMac(
      tester,
      'mac-C',
      then: () async {
        await tester.tap(
          find.descendant(
            of: find.byKey(const ValueKey('share-sheet-recent')),
            matching: find.text('Mia Chen'),
          ),
        );
        await settle(tester);
        await tester.tap(find.byKey(const Key('send_button')));
        await settle(tester);
      },
    ),
    variant: mac,
  );
  testWidgets(
    'mac-D',
    (tester) => renderMac(tester, 'mac-D', brightness: Brightness.light),
    variant: mac,
  );

  test('mac grid', () {
    final frames = [
      for (final name in ['mac-A', 'mac-B', 'mac-C', 'mac-D'])
        img.decodePng(File('${out.path}/$name.png').readAsBytesSync())!,
    ];
    const gap = 40;
    final w = frames.first.width;
    final h = frames.first.height;
    final grid = img.Image(width: 2 * w + 3 * gap, height: 2 * h + 3 * gap);
    img.fill(grid, color: img.ColorRgb8(18, 18, 20));
    for (final (i, frame) in frames.indexed) {
      img.compositeImage(
        grid,
        frame,
        dstX: gap + (i % 2) * (w + gap),
        dstY: gap + (i ~/ 2) * (h + gap),
      );
    }
    File('${out.path}/mac.png').writeAsBytesSync(img.encodePng(grid));
  });

  test('side by side', () {
    final frames = [
      for (final name in ['A', 'B', 'C', 'D', 'E', 'F', 'G', 'H', 'I'])
        img.decodePng(File('${out.path}/$name.png').readAsBytesSync())!,
    ];
    const gap = 40;
    final sheet = img.Image(
      width: frames.fold(0, (w, f) => w + f.width + gap) + gap,
      height: frames.first.height + 2 * gap,
    );
    img.fill(sheet, color: img.ColorRgb8(18, 18, 20));
    var x = gap;
    for (final frame in frames) {
      img.compositeImage(sheet, frame, dstX: x, dstY: gap);
      x += frame.width + gap;
    }
    File('${out.path}/sheet.png').writeAsBytesSync(img.encodePng(sheet));
  });
}
