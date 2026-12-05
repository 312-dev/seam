// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

// ignore_for_file: depend_on_referenced_packages, deprecated_member_use

// Renders the store listing screenshots: the real pages and theme (light,
// cobalt seed) with an invented cast on four stand-in networks, at each
// store's device sizes, to build/store_shots/<device>/<scene>.png, with
// build/store_shots/manifest.json listing every file (device, scene,
// logical size, pixel ratio, pixel size). No captions or device frames;
// the phones and tablets leave their status bar and home indicator insets
// empty, in the app's own background.
//
//   android_phone, iphone   chat_list, merged_chat (both also _dark),
//                           filter_menu, network_scope (WhatsApp picked
//                           there), search ("cabin"), encrypted_chat
//                           (Marcus), sign_in (the server step, matrix.org
//                           typed), network_switcher, send_warning, media,
//                           transcript
//   ipad, android_tablet,   desktop_chat, desktop_switcher, desktop_media,
//                           desktop_network_scope (WhatsApp from the rail),
//                           desktop_encrypted, desktop_sign_in,
//                           desktop_search, desktop_transcript
//   mac, windows            (android_tablet also desktop_chat_list, no chat
//                           open); windows under the app's own title bar, plus
//                           windows_chat_window, a chat in its own window
//                           (the native title bar Windows draws above it
//                           is not part of the render)
//
// The network names and colours are in _networks, to swap in one edit;
// a PNG in test/mockups/store_logos/<bridge ID>.png replaces a network's drawn
// logo. The PNGs there are generic Material Symbols glyphs on each network's
// colour (handset, lock, cloud, headset), none of them a network's own mark.
//
//   flutter test test/mockups/store_shots_test.dart [--plain-name "iphone media"]

import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:ui' as ui;

import 'package:fluffychat/config/setting_keys.dart';
import 'package:fluffychat/config/themes.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pages/chat/chat.dart';
import 'package:fluffychat/pages/chat_list/chat_list.dart';
import 'package:fluffychat/pages/chat_list/title_bar_search.dart';
import 'package:fluffychat/pages/media_browser/media_browser_page.dart';
import 'package:fluffychat/pages/sign_in/sign_in_page.dart';
import 'package:fluffychat/pages/sign_in/view_model/sign_in_view_model.dart';
import 'package:fluffychat/utils/android_spell_check.dart';
import 'package:fluffychat/utils/chat_windows/chat_windows.dart';
import 'package:fluffychat/utils/media_browser/fake_media_browser_source.dart';
import 'package:fluffychat/utils/media_browser/media_browser_source.dart';
import 'package:fluffychat/utils/merged_contacts/conversation.dart';
import 'package:fluffychat/utils/platform_infos.dart';
import 'package:fluffychat/utils/sign_in_flows/sign_in_method.dart';
import 'package:fluffychat/utils/voice_transcription/voice_transcriber.dart';
import 'package:fluffychat/utils/windows_shell_ffi.dart';
import 'package:fluffychat/widgets/chat_windows_host.dart';
import 'package:fluffychat/widgets/layouts/empty_page.dart';
import 'package:fluffychat/widgets/layouts/two_column_layout.dart';
import 'package:fluffychat/widgets/matrix.dart';
import 'package:fluffychat/widgets/mxc_image.dart';
import 'package:fluffychat/widgets/view_model_builder.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:matrix/matrix.dart' hide MediaKind;
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../pages/chat_list/chat_list_fakes.dart';
import '../utils/fake_chat_windows.dart';
import '../utils/merged_contacts/fake_rooms.dart' show setMergedContacts;
import '../widgets/online_status_harness.dart';

const _out = 'build/store_shots';
const _seed = Color(0xFF1A5AD7);

/// The stand-in networks by bridge ID: the name each space carries and the
/// colour of its drawn logo (see [_logo]), which a PNG in
/// `test/mockups/store_logos/<bridge ID>.png` replaces.
const _networks = <String, (String, Color)>{
  'whatsapp': ('WhatsApp', Color(0xFF25D366)),
  'signal': ('Signal', Color(0xFF3A76F0)),
  'telegram': ('Telegram', Color(0xFF2AABEE)),
  'discord': ('Discord', Color(0xFF5865F2)),
};

const _me = '@me:x';
const _myName = 'Jamie Rivera';
const _emilyPhone = '+13125550142';
const _emilyWa = '@whatsapp_13125550142:x';
const _emilySg = '@signal_4f1c9a2e-7b3d-4e8a-9c51-2d6f0b8e3a71:x';
const _sarahPhone = '+13125550163';
const _sarahWa = '@whatsapp_13125550163:x';
const _rossTg = '@telegram_482915736:x';
const _rossWa = '@whatsapp_13125550171:x';

/// A store's device: its logical size, pixel ratio, platform and the
/// status bar and home indicator insets the app leaves clear.
class _Device {
  final String id;
  final Size size;
  final double dpr;
  final TargetPlatform platform;
  final String os;
  final double top;
  final double bottom;

  const _Device(
    this.id,
    this.size,
    this.dpr,
    this.platform,
    this.os, {
    this.top = 0,
    this.bottom = 0,
  });

  bool get windows => os == 'windows';
}

const _androidPhone = _Device(
  'android_phone',
  Size(412, 915),
  3,
  TargetPlatform.android,
  'android',
  top: 36,
  bottom: 20,
);
const _iphone = _Device(
  'iphone',
  Size(440, 956),
  3,
  TargetPlatform.iOS,
  'ios',
  top: 62,
  bottom: 34,
);
const _ipad = _Device(
  'ipad',
  Size(1376, 1032),
  2,
  TargetPlatform.iOS,
  'ios',
  top: 24,
  bottom: 20,
);
const _androidTablet = _Device(
  'android_tablet',
  Size(1280, 720),
  2,
  TargetPlatform.android,
  'android',
  top: 24,
);
const _mac = _Device('mac', Size(1280, 800), 2, TargetPlatform.macOS, 'macos');
const _windows = _Device(
  'windows',
  Size(1536, 864),
  2.5,
  TargetPlatform.windows,
  'windows',
);
const _chatWindow = _Device(
  'windows',
  Size(520, 720),
  2.5,
  TargetPlatform.windows,
  'windows',
);

/// Media the client serves, by media ID: the networks' logos (from
/// test/mockups/store_logos when there, else drawn), avatars (a photograph
/// from test/mockups/store_avatars for the people who have one, an abstract
/// drawing or the letter avatar for the rest), the voice note.
final _media = <String, Uint8List>{};

http.Response _json(int status, Object body) => http.Response(
  jsonEncode(body),
  status,
  headers: {'content-type': 'application/json'},
);

/// A logged-in client named Jamie Rivera whose homeserver serves [_media]
/// and finds the messages in [_searchResults].
class _Client extends OnlineStatusClient {
  _Client(super.clientName, {required super.database});

  @override
  bool isLogged() => true;

  /// End-to-end encryption is on, as in the app; the test has no crypto
  /// library to start it, and without it an encrypted chat has no composer.
  @override
  bool get encryptionEnabled => true;

  @override
  Future<Profile> getProfileFromUserId(
    String userId, {
    bool? getFromRooms,
    bool? cache,
    Duration timeout = const Duration(seconds: 30),
    Duration maxCacheAge = const Duration(days: 1),
  }) async {
    if (userId == userID) {
      return Profile(userId: userId, displayName: _myName);
    }
    return super.getProfileFromUserId(userId, timeout: timeout);
  }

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
    if (path == '/_matrix/client/v3/search') {
      return _json(200, _searchResults());
    }
    for (final MapEntry(:key, :value) in _media.entries) {
      if (path.endsWith('/x/$key')) return http.Response.bytes(value, 200);
    }
    return _json(404, {'errcode': 'M_NOT_FOUND'});
  }
}

Future<Uint8List> _png(ui.Picture picture, int size) async {
  final image = await picture.toImage(size, size);
  final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
  image.dispose();
  return bytes!.buffer.asUint8List();
}

/// A stand-in network logo, 192 square: a white speech bubble on [color],
/// for a network with no PNG of its own in test/mockups/store_logos.
Future<Uint8List> _logo(Color color) {
  final recorder = ui.PictureRecorder();
  final canvas = Canvas(recorder);
  canvas.drawRect(const Rect.fromLTWH(0, 0, 192, 192), Paint()..color = color);
  final white = Paint()
    ..color = const Color(0xFFFFFFFF)
    ..isAntiAlias = true;
  canvas.drawRRect(
    RRect.fromRectAndRadius(
      const Rect.fromLTWH(42, 46, 108, 82),
      const Radius.circular(36),
    ),
    white,
  );
  canvas.drawPath(
    Path()
      ..moveTo(62, 112)
      ..lineTo(52, 150)
      ..quadraticBezierTo(80, 140, 98, 120)
      ..close(),
    white,
  );
  return _png(recorder.endRecording(), 192);
}

/// An abstract avatar, 256 square: a two-colour gradient with a soft
/// blurred shape in it.
Future<Uint8List> _avatar(Color from, Color to, Color blob, Offset at) {
  final recorder = ui.PictureRecorder();
  final canvas = Canvas(recorder);
  canvas.drawRect(
    const Rect.fromLTWH(0, 0, 256, 256),
    Paint()
      ..shader = ui.Gradient.linear(Offset.zero, const Offset(256, 256), [
        from,
        to,
      ]),
  );
  canvas.drawCircle(
    at,
    70,
    Paint()
      ..color = blob
      ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 28),
  );
  return _png(recorder.endRecording(), 256);
}

/// A generic landscape for the media grid: a sky, a sun and two hills.
Future<Uint8List> _picture(int seed) {
  const size = 256.0;
  final random = Random(seed);
  final hue = random.nextDouble() * 360;
  final recorder = ui.PictureRecorder();
  final canvas = Canvas(recorder);
  final sky = HSLColor.fromAHSL(1, hue, 0.55, 0.62).toColor();
  final low = HSLColor.fromAHSL(1, (hue + 40) % 360, 0.5, 0.78).toColor();
  canvas.drawRect(
    const Rect.fromLTWH(0, 0, size, size),
    Paint()
      ..shader = ui.Gradient.linear(Offset.zero, const Offset(0, size), [
        sky,
        low,
      ]),
  );
  canvas.drawCircle(
    Offset(40 + random.nextDouble() * 176, 70),
    26,
    Paint()..color = const Color(0xFFFFF3C4),
  );
  for (var i = 0; i < 2; i++) {
    final hill = HSLColor.fromAHSL(
      1,
      (hue + 150 + i * 20) % 360,
      0.35,
      0.32 + i * 0.1,
    ).toColor();
    final top = 140 + i * 40 + random.nextDouble() * 30;
    final path = Path()
      ..moveTo(0, size)
      ..quadraticBezierTo(
        random.nextDouble() * size,
        top - 60,
        size,
        top + random.nextDouble() * 20,
      )
      ..lineTo(size, size);
    canvas.drawPath(path, Paint()..color = hill);
  }
  return _png(recorder.endRecording(), 256);
}

Future<void> _makeMedia() async {
  if (_media.isNotEmpty) return;
  for (final MapEntry(:key, :value) in _networks.entries) {
    final file = File('test/mockups/store_logos/$key.png');
    _media['logo-$key'] = file.existsSync()
        ? file.readAsBytesSync()
        : await _logo(value.$2);
  }
  _media['av-emily'] = await _avatar(
    const Color(0xFFF2A65A),
    const Color(0xFFD1495B),
    const Color(0xFFFFE3B3),
    const Offset(90, 80),
  );
  _media['av-priya'] = await _avatar(
    const Color(0xFF5BC0BE),
    const Color(0xFF3A506B),
    const Color(0xFFC6F1E7),
    const Offset(170, 100),
  );
  _media['av-natalie'] = await _avatar(
    const Color(0xFF9D8DF1),
    const Color(0xFF4C3B9E),
    const Color(0xFFF6C3E8),
    const Offset(110, 170),
  );
  // A photograph named after a person's avatar key replaces whatever was
  // drawn for that key.
  final photos = Directory('test/mockups/store_avatars');
  if (photos.existsSync()) {
    for (final file in photos.listSync().whereType<File>()) {
      final name = file.uri.pathSegments.last;
      if (!name.endsWith('.png')) continue;
      _media['av-${name.substring(0, name.length - 4)}'] = file
          .readAsBytesSync();
    }
  }
}

/// The manifest's entry for each file written, kept across runs of single
/// scenes.
void _record(_Device device, String scene, ui.Image image) {
  final file = File('$_out/manifest.json');
  final entries = <String, Object?>{};
  if (file.existsSync()) {
    for (final entry in jsonDecode(file.readAsStringSync()) as List) {
      entries[(entry as Map)['file'] as String] = entry;
    }
  }
  final path = '${device.id}/$scene.png';
  entries[path] = {
    'file': path,
    'device': device.id,
    'scene': scene,
    'logical': [device.size.width, device.size.height],
    'dpr': device.dpr,
    'pixels': [image.width, image.height],
  };
  final sorted = entries.keys.toList()..sort();
  file.writeAsStringSync(
    const JsonEncoder.withIndent(
      '  ',
    ).convert([for (final key in sorted) entries[key]]),
  );
}

void main() {
  late _Client client;

  setUpAll(() async {
    final loader = FontLoader('GoogleSansFlex');
    for (final weight in ['Regular', 'Medium', 'SemiBold', 'Bold']) {
      final file = File(
        'assets/fonts/google_sans_flex/GoogleSansFlex-$weight.ttf',
      );
      loader.addFont(
        Future.value(ByteData.sublistView(file.readAsBytesSync())),
      );
    }
    await loader.load();
    final icons = File(
      '${File(Platform.resolvedExecutable).parent.parent.parent.path}'
      '/material_fonts/MaterialIcons-Regular.otf',
    );
    expect(icons.existsSync(), isTrue, reason: icons.path);
    await (FontLoader(
          'MaterialIcons',
        )..addFont(Future.value(ByteData.sublistView(icons.readAsBytesSync()))))
        .load();
    Directory(_out).createSync(recursive: true);
  });

  setUp(() async {
    client = await setUpFakeChatList(
      'store shots',
      create: (name, database) => _Client(name, database: database),
    );
    client.serve();
    // Typing would tell a server the fake client has none of.
    await AppSettings.sendTypingNotifications.setItem(false);
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
      ..setMockMessageHandler(
        'dev.flutter.pigeon.wakelock_plus_platform_interface.WakelockPlusApi.toggle',
        (_) async =>
            const StandardMessageCodec().encodeMessage(<Object?>[null]),
      )
      ..setMockMethodCallHandler(
        const MethodChannel(AndroidSpellCheckService.channelName),
        (_) async => const <Object?>[],
      )
      ..setMockMethodCallHandler(
        const MethodChannel('im.fluffychat.flutter_shortcuts_new'),
        (_) async => null,
      )
      ..setMockMethodCallHandler(
        const MethodChannel('com.ryanheise.just_audio.methods'),
        (_) async => <String, Object?>{},
      );
    await _cast(client);
  });

  tearDown(() {
    PlatformInfos.debugOperatingSystem = null;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
      ..setMockMethodCallHandler(
        const MethodChannel(AndroidSpellCheckService.channelName),
        null,
      )
      ..setMockMethodCallHandler(
        const MethodChannel('im.fluffychat.flutter_shortcuts_new'),
        null,
      );
    tearDownFakeChatList(client);
  });

  Future<void> settle(WidgetTester tester, [int rounds = 8]) async {
    for (var i = 0; i < rounds; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)),
      );
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  /// Fills every media thumbnail on screen with a generated picture.
  Future<void> fillThumbnails(WidgetTester tester) async {
    for (var pass = 0; pass < 2; pass++) {
      for (final element in find.byType(MxcImage).evaluate().toList()) {
        final image = element.widget as MxcImage;
        final key = image.cacheKey;
        final name = image.cacheName;
        if (key == null || name == null) continue;
        if (!key.contains('/media')) continue;
        if (MxcImage.isCached(name, key)) continue;
        final bytes = await tester.runAsync(() => _picture(key.hashCode));
        MxcImage.prime(cacheName: name, cacheKey: key, bytes: bytes!);
        (element as StatefulElement).markNeedsBuild();
      }
      await settle(tester);
    }
  }

  /// Renders [page] on [device] as [scene]: at [location] in a router whose
  /// `/rooms` is [root] (an empty page unless given), with [act] run before
  /// the frame is taken.
  Future<void> shoot(
    WidgetTester tester,
    _Device device,
    String scene, {
    Widget? page,
    Widget? root,
    Brightness brightness = Brightness.light,
    Future<void> Function()? act,
    bool media = false,
    Widget Function(Widget app)? wrap,
    TransitionBuilder? builder,
  }) async {
    debugDefaultTargetPlatformOverride = device.platform;
    PlatformInfos.debugOperatingSystem = device.os;
    final dpr = device.dpr;
    tester.view.physicalSize = device.size * dpr;
    tester.view.devicePixelRatio = dpr;
    final insets = FakeViewPadding(
      top: device.top * dpr,
      bottom: device.bottom * dpr,
    );
    tester.view.padding = insets;
    tester.view.viewPadding = insets;
    addTearDown(tester.view.reset);
    // Real shadows: tests otherwise draw each one as a black outline. Put
    // back before the test ends, which checks it.
    debugDisableShadows = false;
    // The composer asks for spell check, which iOS and macOS answer
    // natively: here a service that finds nothing.
    tester.platformDispatcher.nativeSpellCheckServiceDefinedTestValue = true;
    addTearDown(tester.platformDispatcher.clearNativeSpellCheckServiceDefined);
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.spellCheck,
      (_) async => null,
    );
    await tester.runAsync(_makeMedia);
    final prefs = await SharedPreferences.getInstance();
    final router = GoRouter(
      initialLocation: page == null ? '/rooms' : '/rooms/shot',
      routes: [
        GoRoute(
          path: '/rooms',
          builder: (_, _) => root ?? const Scaffold(),
          routes: [GoRoute(path: 'shot', builder: (_, _) => page!)],
        ),
      ],
    );
    Widget app = Builder(
      builder: (context) => MaterialApp.router(
        debugShowCheckedModeBanner: false,
        theme: FluffyThemes.buildTheme(context, brightness, _seed),
        localizationsDelegates: L10n.localizationsDelegates,
        supportedLocales: L10n.supportedLocales,
        routerConfig: router,
        builder:
            builder ??
            (device.windows
                ? (context, child) => WindowsChrome(
                    showChatList: () => router.go('/rooms'),
                    child: child!,
                  )
                : null),
      ),
    );
    if (wrap != null) app = wrap(app);
    await tester.pumpWidget(
      RepaintBoundary(
        key: const ValueKey('shot'),
        child: Provider<MatrixState>.value(
          value: FakeChatMatrix(client, prefs),
          child: app,
        ),
      ),
    );
    await settle(tester);
    await settle(tester);
    if (media) await fillThumbnails(tester);
    // The keyboard stays down: nothing has focus unless [act] gives it.
    FocusManager.instance.primaryFocus?.unfocus();
    await settle(tester, 2);
    await act?.call();
    await settle(tester);
    if (media) await fillThumbnails(tester);
    expect(tester.takeException(), isNull);
    final boundary = tester.renderObject<RenderRepaintBoundary>(
      find.byKey(const ValueKey('shot')),
    );
    await tester.runAsync(() async {
      final image = await boundary.toImage(pixelRatio: dpr);
      expect(image.width, (device.size.width * dpr).round());
      expect(image.height, (device.size.height * dpr).round());
      final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
      File('$_out/${device.id}/$scene.png')
        ..createSync(recursive: true)
        ..writeAsBytesSync(bytes!.buffer.asUint8List());
      _record(device, scene, image);
      image.dispose();
    });
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 21));
    debugDisableShadows = true;
    debugDefaultTargetPlatformOverride = null;
  }

  const merged = ChatPage(roomId: '!emily-sg:x', contactId: 'c_1');
  const chatList = ChatList(activeChat: null);

  /// The chat list with [side] beside it, [active] (Emily's merged chat
  /// unless given) marked in the list.
  Widget columns(Widget side, {String? space, String? active}) =>
      TwoColumnLayout(
        mainView: ChatList(
          activeChat: active ?? mergedContactActiveChat('c_1'),
          activeSpace: space,
          displayNavigationRail: true,
        ),
        sideView: side,
      );

  Future<void> openFilterMenu(WidgetTester tester) async {
    await tester.tap(find.text('All chats'));
    await settle(tester);
  }

  /// Narrows the list to WhatsApp from the title's menu.
  Future<void> pickWhatsApp(WidgetTester tester) async {
    await openFilterMenu(tester);
    await tester.tap(
      find.descendant(
        of: find.byType(PopupMenuItem<String>),
        matching: find.text('WhatsApp'),
      ),
    );
    await settle(tester);
  }

  /// Types "cabin" into the chat list's search: the title bar's field on
  /// Windows, the list header's field in the wide layout elsewhere, the
  /// search button's field on a phone.
  Future<void> searchCabin(WidgetTester tester, _Device device) async {
    final Finder field;
    if (device.windows) {
      field = find.descendant(
        of: find.byType(TitleBarSearchField),
        matching: find.byType(TextField),
      );
    } else if (device.size.width >= 840) {
      field = find.widgetWithText(TextField, 'Search').first;
    } else {
      await tester.tap(find.byTooltip('Search'));
      await settle(tester);
      field = find.byType(TextField).last;
    }
    await tester.tap(field);
    await settle(tester);
    await tester.enterText(field, 'cabin');
    await tester.pump(const Duration(milliseconds: 600));
    await settle(tester);
    await settle(tester);
  }

  Future<void> seedTranscript(WidgetTester tester) => tester.runAsync(() async {
    try {
      await VoiceTranscriber.cache.put(_voiceEventId, _transcript);
    } catch (_) {
      // Kept in memory before the file is written, which needs the
      // path_provider plugin the test does not have.
    }
  });

  /// The sign-in server step a signed-out person sees, with "matrix.org"
  /// typed and looked up. The lookup answers that it signs in on its own
  /// page (OIDC) without going to the network.
  Future<void> shootSignIn(WidgetTester tester, _Device device, String scene) =>
      shoot(
        tester,
        device,
        scene,
        // As SignInPage builds it for someone signed out on this device.
        page: WindowsTitleBarSeeThrough(
          child: ViewModelBuilder(
            create: () => SignInViewModel(
              null,
              signUp: false,
              checkServer: (_) async => SignInMethod.oidc,
            ),
            builder: (context, viewModel, _) =>
                ServerStepView(viewModel: viewModel, signUp: false),
          ),
        ),
        act: () async {
          final field = find.byType(TextField);
          await tester.tap(field);
          await tester.enterText(field, 'matrix.org');
          await tester.pump(SignInViewModel.lookupDelay);
          await settle(tester);
        },
      );

  Future<void> openNetworkMenu(WidgetTester tester) async {
    await tester.tap(find.byKey(const ValueKey('network-menu-button')));
    await settle(tester);
    FocusManager.instance.primaryFocus?.unfocus();
  }

  FakeMediaBrowserSource mediaSource() {
    final items = _mediaItems();
    final source = FakeMediaBrowserSource({
      for (final kind in MediaKind.values)
        kind: [
          for (final item in items)
            if (item.kind == kind) item,
        ],
    });
    for (final kind in MediaKind.values) {
      source.loadMore(kind, pageSize: 1000);
    }
    return source;
  }

  for (final phone in [_androidPhone, _iphone]) {
    final id = phone.id;
    for (final brightness in Brightness.values) {
      final suffix = brightness == Brightness.dark ? '_dark' : '';
      testWidgets(
        '$id chat_list$suffix',
        (tester) => shoot(
          tester,
          phone,
          'chat_list$suffix',
          root: chatList,
          brightness: brightness,
        ),
      );
      testWidgets('$id merged_chat$suffix', (tester) async {
        _quiet(client);
        await shoot(
          tester,
          phone,
          'merged_chat$suffix',
          page: merged,
          brightness: brightness,
        );
      });
    }
    testWidgets('$id network_switcher', (tester) async {
      _quiet(client);
      await shoot(
        tester,
        phone,
        'network_switcher',
        page: merged,
        act: () => openNetworkMenu(tester),
      );
    });
    testWidgets('$id filter_menu', (tester) async {
      await shoot(
        tester,
        phone,
        'filter_menu',
        root: chatList,
        act: () => openFilterMenu(tester),
      );
    });
    testWidgets('$id network_scope', (tester) async {
      await shoot(
        tester,
        phone,
        'network_scope',
        root: chatList,
        act: () => pickWhatsApp(tester),
      );
    });
    testWidgets('$id search', (tester) async {
      await shoot(
        tester,
        phone,
        'search',
        root: chatList,
        act: () => searchCabin(tester, phone),
      );
    });
    testWidgets('$id encrypted_chat', (tester) async {
      _quiet(client);
      await shoot(
        tester,
        phone,
        'encrypted_chat',
        page: const ChatPage(roomId: '!marcus:x'),
      );
    });
    testWidgets(
      '$id sign_in',
      (tester) => shootSignIn(tester, phone, 'sign_in'),
    );
    testWidgets('$id send_warning', (tester) async {
      _quiet(client);
      setMergedContacts(client, _contact(sendVia: '!emily-wa:x'));
      await shoot(
        tester,
        phone,
        'send_warning',
        page: merged,
        act: () async {
          await tester.enterText(
            find.byKey(const Key('chat_input_field')),
            'Running five minutes late',
          );
          await settle(tester);
          await tester.tap(find.byKey(const Key('send_button')));
          await settle(tester);
        },
      );
    });
    testWidgets('$id media', (tester) async {
      final source = mediaSource();
      addTearDown(source.dispose);
      await shoot(
        tester,
        phone,
        'media',
        page: MediaBrowserPage(contactId: 'c_1', source: source),
        media: true,
      );
    });
    testWidgets('$id transcript', (tester) async {
      _quiet(client);
      await seedTranscript(tester);
      await shoot(
        tester,
        phone,
        'transcript',
        page: const ChatPage(roomId: '!sarah-wa:x'),
        act: () async {
          await tester.tap(find.text('Show transcript'));
          await settle(tester);
        },
      );
    });
  }

  for (final device in [_ipad, _androidTablet, _mac, _windows]) {
    testWidgets('${device.id} desktop_network_scope', (tester) async {
      _quiet(client, keepListUnread: true);
      await shoot(
        tester,
        device,
        'desktop_network_scope',
        page: columns(merged, space: '!sp-whatsapp:x'),
      );
    });
    testWidgets('${device.id} desktop_encrypted', (tester) async {
      _quiet(client, keepListUnread: true);
      await shoot(
        tester,
        device,
        'desktop_encrypted',
        page: columns(const ChatPage(roomId: '!marcus:x'), active: '!marcus:x'),
      );
    });
    testWidgets(
      '${device.id} desktop_sign_in',
      (tester) => shootSignIn(tester, device, 'desktop_sign_in'),
    );
    testWidgets('${device.id} desktop_search', (tester) async {
      _quiet(client, keepListUnread: true);
      await shoot(
        tester,
        device,
        'desktop_search',
        page: columns(merged),
        act: () => searchCabin(tester, device),
      );
    });
    testWidgets('${device.id} desktop_transcript', (tester) async {
      _quiet(client, keepListUnread: true);
      await seedTranscript(tester);
      await shoot(
        tester,
        device,
        'desktop_transcript',
        page: columns(
          const ChatPage(roomId: '!sarah-wa:x'),
          active: '!sarah-wa:x',
        ),
        act: () async {
          await tester.tap(find.text('Show transcript'));
          await settle(tester);
        },
      );
    });
    testWidgets('${device.id} desktop_chat', (tester) async {
      _quiet(client, keepListUnread: true);
      await shoot(tester, device, 'desktop_chat', page: columns(merged));
    });
    testWidgets('${device.id} desktop_switcher', (tester) async {
      _quiet(client, keepListUnread: true);
      await shoot(
        tester,
        device,
        'desktop_switcher',
        page: columns(merged),
        act: () => openNetworkMenu(tester),
      );
    });
  }

  // The list with no chat open, as the app starts on a tablet.
  testWidgets('android_tablet desktop_chat_list', (tester) async {
    await shoot(
      tester,
      _androidTablet,
      'desktop_chat_list',
      page: const TwoColumnLayout(
        mainView: ChatList(activeChat: null, displayNavigationRail: true),
        sideView: EmptyPage(),
      ),
    );
  });

  for (final device in [_ipad, _androidTablet, _mac, _windows]) {
    testWidgets('${device.id} desktop_media', (tester) async {
      _quiet(client, keepListUnread: true);
      final source = mediaSource();
      addTearDown(source.dispose);
      await shoot(
        tester,
        device,
        'desktop_media',
        page: columns(MediaBrowserPage(contactId: 'c_1', source: source)),
        media: true,
      );
    });
  }

  testWidgets('windows windows_chat_window', (tester) async {
    _quiet(client);
    final windows = installFakeChatWindows();
    addTearDown(removeFakeChatWindows);
    const target = ChatWindowTarget.contact('c_1');
    ChatWindows.instance.open(target, title: 'Emily Carter');
    await shoot(
      tester,
      _chatWindow,
      'windows_chat_window',
      root: merged,
      builder: (context, child) => ChatWindowPane(child: child!),
      wrap: (app) => ChatWindowScope(
        target: target,
        handle: windows.windows.single,
        child: app,
      ),
    );
  });
}

// The cast.

const _voiceEventId = r'$sarah-voice';
const _marcus = '@marcus.bell:x';
const _transcript =
    "Hey, it's me. I found the cabin photos, sending them tonight. Call me "
    "when you're out of the meeting?";

/// Emily's two chats, linked, sending on [sendVia].
Map<String, Object?> _contact({String sendVia = '!emily-sg:x'}) => {
  'c_1': {
    'rooms': ['!emily-wa:x', '!emily-sg:x'],
    'send_via': sendVia,
    'updated': 1,
  },
};

/// No unread counts in the chats a scene opens, so no unread marker shows
/// in them; the list beside them keeps its counts when [keepListUnread].
void _quiet(Client client, {bool keepListUnread = false}) {
  for (final room in client.rooms) {
    if (keepListUnread && !room.id.startsWith('!emily')) continue;
    room.notificationCount = 0;
  }
}

/// Today at 9:41, the screenshots' "now", and [days] before it at [hour]
/// and [minute].
DateTime _at(int days, int hour, int minute) {
  final now = DateTime.now();
  return DateTime(now.year, now.month, now.day - days, hour, minute);
}

Event _message(
  Room room,
  String id,
  String sender,
  DateTime time,
  String body,
) => Event(
  content: {'msgtype': 'm.text', 'body': body},
  type: EventTypes.Message,
  eventId: '\$$id',
  senderId: sender,
  originServerTs: time,
  room: room,
);

void _member(Room room, String user, String name, {String? avatar}) =>
    room.setState(
      StrippedStateEvent(
        type: EventTypes.RoomMember,
        content: {
          'membership': 'join',
          'displayname': name,
          'avatar_url': ?avatar,
        },
        senderId: user,
        stateKey: user,
      ),
    );

/// The phone number a bridge publishes in [ghost]'s profile, as the app
/// caches it after asking.
Future<void> _publishPhone(String ghost, String phone) =>
    AppSettings.store.setString(
      'chat.fluffy.merged_contacts.profile.$ghost',
      jsonEncode({
        'fetched': DateTime.now().millisecondsSinceEpoch,
        'value': ['tel:$phone'],
      }),
    );

Future<void> _cast(_Client client) async {
  final spaces = <String, List<String>>{
    for (final key in _networks.keys) key: [],
  };

  /// A direct chat with [ghost], through [bridge] when given, whose
  /// messages are [messages] (time, from them, body), oldest first.
  FakeChatListRoom direct(
    String id,
    String name,
    String ghost,
    String? bridge,
    List<(DateTime, bool, String)> messages, {
    int unread = 0,
    String? avatar,
    String? phone,
  }) {
    final room = addFakeChat(
      client,
      id,
      name,
      partner: ghost,
      notificationCount: unread,
    );
    if (bridge != null) {
      addFakeBridge(
        room,
        bot: '@${bridge}bot:x',
        network: _networks[bridge]!.$1,
      );
      spaces[bridge]!.add(id);
    }
    _member(
      room,
      ghost,
      name,
      avatar: avatar == null ? null : 'mxc://x/$avatar',
    );
    _member(room, _me, _myName);
    room.timelineEvents = [
      for (final (i, (time, theirs, body)) in messages.indexed)
        _message(room, '$id-$i', theirs ? ghost : _me, time, body),
    ];
    room.lastEvent = room.timelineEvents!.last;
    if (phone != null) _publishPhone(ghost, phone);
    return room;
  }

  // Emily on WhatsApp and Signal, one contact.
  final emilyWa = direct(
    '!emily-wa:x',
    'Emily Carter',
    _emilyWa,
    'whatsapp',
    [
      (_at(1, 18, 12), true, 'Are we still on for Saturday?'),
      (_at(1, 18, 13), false, 'Yes! 7 at the noodle place on Clark'),
      (_at(1, 18, 15), true, "Perfect, I'll book a table for four"),
    ],
    avatar: 'av-emily',
    phone: _emilyPhone,
  )..pin(0.1);
  final emilySg = direct(
    '!emily-sg:x',
    'Emily Carter',
    _emilySg,
    'signal',
    [
      (_at(0, 9, 32), true, "Switched phones, I'm on this one now"),
      (_at(0, 9, 33), true, 'Can you bring the board games?'),
      (_at(0, 9, 35), false, 'Already packed. See you at 7'),
      (_at(0, 9, 40), true, "You're a lifesaver"),
    ],
    unread: 2,
    avatar: 'av-emily',
    phone: _emilyPhone,
  )..pin(0.1);
  for (final room in [emilyWa, emilySg]) {
    room.recordTexts = true;
  }
  setMergedContacts(client, _contact());

  // Sunday Supper Club, a WhatsApp group.
  final supper = addFakeBridgedGroup(
    client,
    '!supper:x',
    name: 'Sunday Supper Club',
    bot: '@whatsappbot:x',
    network: 'WhatsApp',
    groupDm: false,
    people: {
      _emilyWa: 'Emily Carter',
      _rossWa: 'Ross Parker',
      '@whatsapp_13125550127:x': 'Megan Hayes',
      '@whatsapp_13125550135:x': 'Malik Johnson',
    },
  );
  _member(supper, _me, _myName);
  client.serverMembers['!supper:x'] = [];
  supper.notificationCount = 5;
  supper.timelineEvents = [
    _message(
      supper,
      'supper-0',
      _emilyWa,
      _at(0, 9, 24),
      'Who is bringing what on Sunday?',
    ),
    _message(
      supper,
      'supper-1',
      _rossWa,
      _at(0, 9, 31),
      "I'll bring the tamales",
    ),
  ];
  supper.lastEvent = supper.timelineEvents!.last;
  supper.pin(0.2);
  spaces['whatsapp']!.add('!supper:x');

  // Marcus, a plain Matrix chat with end-to-end encryption, which he
  // switched on.
  final marcus = direct('!marcus:x', 'Marcus Bell', _marcus, null, [
    (_at(0, 8, 51), true, 'Still up for climbing?'),
    (_at(0, 8, 53), false, 'Yes! My shoulder feels fine again'),
    (_at(0, 8, 55), true, 'Nice. I booked us the late slot'),
    (_at(0, 8, 56), true, 'Bring chalk, mine ran out'),
    (_at(0, 9, 10), false, 'Got it. Ramen after?'),
    (_at(0, 9, 12), true, 'Obviously. The place by the station'),
  ], avatar: 'av-marcus')..pin(0.3);
  final encryption = Event(
    content: {'algorithm': AlgorithmTypes.megolmV1AesSha2},
    type: EventTypes.Encryption,
    eventId: r'$marcus-encryption',
    senderId: _marcus,
    stateKey: '',
    originServerTs: _at(0, 8, 50),
    room: marcus,
  );
  marcus
    ..setState(encryption)
    ..timelineEvents = [encryption, ...marcus.timelineEvents!];
  // His phone, verified: the device the chat encrypts to.
  const device = 'MARCUSPHONE';
  client.userDeviceKeys[_marcus] = DeviceKeysList(_marcus, client)
    ..deviceKeys[device] = DeviceKeys.fromDb({
      'user_id': _marcus,
      'device_id': device,
      'content': jsonEncode({
        'user_id': _marcus,
        'device_id': device,
        'algorithms': [
          AlgorithmTypes.olmV1Curve25519AesSha2,
          AlgorithmTypes.megolmV1AesSha2,
        ],
        'keys': {
          'curve25519:$device': 'k3nJiCurveKeyMockupOnly0000000000000000000',
          'ed25519:$device': 'k3nJiEdKeyMockupOnly000000000000000000000000',
        },
        'signatures': {
          _marcus: {'ed25519:$device': 'mockup-signature'},
        },
      }),
      'verified': true,
      'blocked': false,
      'last_active': _at(0, 9, 12).millisecondsSinceEpoch,
    }, client);

  direct(
    '!priya:x',
    'Priya Raman',
    '@signal_9b2e6d40-1a7c-4f35-8e0d-5c3b7a9f2e14:x',
    'signal',
    [(_at(0, 8, 47), true, 'Landed! Grabbing my bag now')],
    unread: 1,
    avatar: 'av-priya',
  );
  direct('!ross:x', 'Ross Parker', _rossTg, 'telegram', [
    (_at(0, 8, 2), true, 'Which trailhead again?'),
    (_at(0, 8, 5), false, 'Sending the trail map now'),
  ]);

  // Trailheads, a Matrix group.
  final trail = FakeChatListRoom(id: '!trail:x', client: client);
  trail.setState(
    StrippedStateEvent(
      type: EventTypes.RoomName,
      content: {'name': 'Trailheads'},
      senderId: '@marcus.bell:x',
      stateKey: '',
    ),
  );
  for (final (user, name) in [
    ('@marcus.bell:x', 'Marcus Bell'),
    ('@sarah.mitchell:x', 'Sarah Mitchell'),
    ('@natalie.ward:x', 'Natalie Ward'),
    (_me, _myName),
  ]) {
    _member(trail, user, name);
  }
  trail.summary = RoomSummary.fromJson({
    'm.heroes': ['@marcus.bell:x', '@sarah.mitchell:x', '@natalie.ward:x'],
    'm.joined_member_count': 4,
    'm.invited_member_count': 0,
  });
  client.serverMembers['!trail:x'] = [];
  trail.timelineEvents = [
    _message(
      trail,
      'trail-0',
      '@sarah.mitchell:x',
      _at(0, 7, 30),
      'Sunrise hike Saturday, 6:15 at the north lot',
    ),
  ];
  trail.lastEvent = trail.timelineEvents!.last;
  client.rooms.add(trail);

  // Sarah, whose last message is a voice note.
  final sarah = direct('!sarah-wa:x', 'Sarah Mitchell', _sarahWa, 'whatsapp', [
    (_at(1, 15, 40), true, 'That cabin trip was so good'),
    (_at(1, 15, 42), false, 'Already planning the next one'),
    (_at(1, 15, 43), false, 'Same lake, more days'),
    (_at(1, 16, 2), true, 'Are you around this weekend?'),
    (_at(1, 16, 5), false, 'After the hike works for me'),
  ], phone: _sarahPhone, avatar: 'av-sarah');
  final voice = Event(
    content: {
      'msgtype': MessageTypes.Audio,
      'body': 'Voice message.ogg',
      'url': 'mxc://x/voice',
      'info': {'mimetype': 'audio/ogg', 'duration': 9000, 'size': 36000},
      'org.matrix.msc1767.audio': {
        'duration': 9000,
        'waveform': [
          for (var i = 0; i < 40; i++)
            (300 + 600 * (0.5 + 0.5 * sin(i * 0.7)) * (i % 3 == 0 ? 1 : 0.6))
                .round(),
        ],
      },
      'org.matrix.msc3245.voice': {},
    },
    type: EventTypes.Message,
    eventId: _voiceEventId,
    senderId: _sarahWa,
    originServerTs: _at(1, 17, 48),
    room: sarah,
  );
  sarah.timelineEvents = [...sarah.timelineEvents!, voice];
  sarah.lastEvent = voice;

  direct('!natalie:x', 'Natalie Ward', '@discord_381726450918273024:x', 'discord', [
    (_at(2, 21, 40), false, 'That last round was close'),
    (_at(2, 21, 44), true, 'gg, same time next week'),
  ], avatar: 'av-natalie');
  direct('!mom:x', 'Mom', '@whatsapp_13125550118:x', 'whatsapp', [
    (_at(3, 19, 5), true, 'Did you get the recipe I sent'),
  ]);
  direct('!elliot:x', 'Elliot Brooks', '@telegram_715203948:x', 'telegram', [
    (_at(4, 22, 10), true, 'Thanks again for the ride'),
  ]);
  direct(
    '!lucia:x',
    'Lucia Fernandez',
    '@signal_c83a1f57-2d94-4b6e-a0f8-71e5d3c29b06:x',
    'signal',
    [(_at(5, 12, 30), true, 'Happy birthday!! Dinner is on me')],
  );
  direct('!jake:x', 'Jake Miller', '@telegram_609174235:x', 'telegram', [
    (_at(6, 15, 20), true, 'Found a spot for the van, see you there'),
  ], avatar: 'av-jake');
  direct('!lauren:x', 'Lauren Price', '@whatsapp_13125550146:x', 'whatsapp', [
    (_at(10, 18, 30), true, 'The photos came out really nice'),
  ]);
  direct('!matt:x', 'Matt Sullivan', '@whatsapp_13125550189:x', 'whatsapp', [
    (_at(12, 20, 15), false, 'Thanks for the recipe, it turned out great'),
  ]);
  direct('!megan:x', 'Megan Hayes', '@whatsapp_13125550127:x', 'whatsapp', [
    (_at(14, 9, 50), true, 'Can you send me the playlist from the party?'),
  ], avatar: 'av-megan');
  direct('!malik:x', 'Malik Johnson', '@whatsapp_13125550135:x', 'whatsapp', [
    (
      _at(16, 17, 25),
      false,
      'Good luck with the move, let me know if you need a hand',
    ),
  ]);

  for (final MapEntry(key: bridge, value: children) in spaces.entries) {
    addFakeSpace(
      client,
      '!sp-$bridge:x',
      _networks[bridge]!.$1,
      children,
    ).setState(
      StrippedStateEvent(
        type: EventTypes.RoomAvatar,
        content: {'url': 'mxc://x/logo-$bridge'},
        senderId: '@${bridge}bot:x',
        stateKey: '',
      ),
    );
  }
  // Emily is reachable right now.
  client.presences[_emilySg] = CachedPresence(
    PresenceType.online,
    null,
    null,
    true,
    _emilySg,
  );
}

List<MediaItem> _mediaItems() {
  const rooms = [('!emily-sg:x', 'signal'), ('!emily-wa:x', 'whatsapp')];
  final now = _at(0, 9, 30);
  MediaItem item(
    MediaKind kind,
    int i, {
    String? url,
    String? title,
    String? fileName,
    String? mimeType,
    int? sizeBytes,
  }) {
    final (roomId, network) = rooms[i % rooms.length];
    return MediaItem(
      eventId: '\$${kind.name}$i',
      roomId: roomId,
      networkId: network,
      kind: kind,
      sentAt: now.subtract(Duration(hours: 9 * i + kind.index)),
      senderId: i % 3 == 1 ? _me : (network == 'signal' ? _emilySg : _emilyWa),
      mxc: Uri.parse('mxc://x/media-${kind.name}$i'),
      thumbnailMxc: kind == MediaKind.video
          ? Uri.parse('mxc://x/media-${kind.name}${i}thumb')
          : null,
      duration: kind == MediaKind.video ? Duration(seconds: 8 + i * 5) : null,
      url: url == null ? null : Uri.parse(url),
      title: title,
      fileName: fileName,
      sizeBytes: sizeBytes,
      mimeType: mimeType,
    );
  }

  const links = [
    ('Trail map and parking', 'https://parks.example.org/trails/ridge-loop'),
    ('Cabin listing, 3 bedrooms', 'https://stays.example.com/listing/48213'),
    ('Board game night: rules', 'https://games.example.org/rules'),
    ('Weekend forecast', 'https://weather.example.com/forecast'),
  ];
  const files = [
    ('supper-club-menu.pdf', 'application/pdf', 248000),
    ('cabin-checklist.txt', 'text/plain', 2100),
    ('hike-photos.zip', 'application/zip', 48200000),
  ];
  return [
    for (var i = 0; i < 46; i++) item(MediaKind.image, i),
    for (var i = 0; i < 9; i++) item(MediaKind.video, i),
    for (var i = 0; i < links.length; i++)
      item(MediaKind.link, i, title: links[i].$1, url: links[i].$2),
    for (var i = 0; i < files.length; i++)
      item(
        MediaKind.file,
        i,
        fileName: files[i].$1,
        mimeType: files[i].$2,
        sizeBytes: files[i].$3,
      ),
  ];
}

/// What the homeserver's message search answers, whatever the query: five
/// messages about the cabin, in Sarah's, Emily's and the Trailheads chats.
Map<String, Object?> _searchResults() {
  Map<String, Object?> result(
    String room,
    String id,
    String sender,
    String name,
    DateTime time,
    String body,
  ) => {
    'rank': 1,
    'result': {
      'type': EventTypes.Message,
      'room_id': room,
      'event_id': '\$$id',
      'sender': sender,
      'origin_server_ts': time.millisecondsSinceEpoch,
      'content': {'msgtype': 'm.text', 'body': body},
    },
    'context': {
      'profile_info': {
        sender: {'displayname': name},
      },
    },
  };
  return {
    'search_categories': {
      'room_events': {
        'count': 5,
        'highlights': ['cabin'],
        'results': [
          result(
            '!sarah-wa:x',
            '!sarah-wa:x-0',
            _sarahWa,
            'Sarah Mitchell',
            _at(1, 15, 40),
            'That cabin trip was so good',
          ),
          result(
            '!emily-sg:x',
            'emily-sheets',
            _emilySg,
            'Emily Carter',
            _at(2, 19, 22),
            'Do we need to bring sheets for the cabin?',
          ),
          result(
            '!sarah-wa:x',
            'sarah-photos',
            _me,
            _myName,
            _at(3, 11, 2),
            'Send me the cabin photos when you get a chance',
          ),
          result(
            '!trail:x',
            'trail-cabin',
            '@marcus.bell:x',
            'Marcus Bell',
            _at(3, 20, 12),
            'Who has the key to the cabin?',
          ),
          result(
            '!emily-wa:x',
            'emily-cabin',
            _emilyWa,
            'Emily Carter',
            _at(6, 13, 5),
            'Cabin listing, 3 bedrooms: https://stays.example.com/listing/48213',
          ),
        ],
      },
    },
  };
}
