// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

// ignore_for_file: depend_on_referenced_packages

import 'dart:convert';
import 'dart:io';

import 'package:fluffychat/config/setting_keys.dart';
import 'package:fluffychat/config/themes.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pages/chat/chat.dart';
import 'package:fluffychat/utils/android_spell_check.dart';
import 'package:fluffychat/utils/link_preview.dart';
import 'package:fluffychat/utils/platform_infos.dart';
import 'package:fluffychat/widgets/matrix.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:image/image.dart' as img;
import 'package:material_ui/material_ui.dart';
import 'package:matrix/matrix.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../chat_list/chat_list_fakes.dart';

const youTubeLink = 'https://www.youtube.com/watch?v=X7sbn9LMZOg';
const storyLink = 'https://example.com/story';
const vimeoLink = 'https://vimeo.com/76979871';
const clipLink = 'https://news.example.com/clip';
const clipFile = 'https://cdn.example.com/clip.mp4';
const spotifyLink = 'https://open.spotify.com/track/4cOdK2wGLETKBW3PvgPWqT';
const appleMusicLink =
    'https://music.apple.com/us/album/blue-in-green/1440858598?i=1440858609';

/// A logged-in fake client whose homeserver answers `preview_url` from
/// [previews] and serves the pictures in [media], and records every
/// address it is asked for in [requests].
class LinkCardClient extends FakeChatListClient {
  LinkCardClient(super.clientName, {required super.database});

  @override
  bool isLogged() => true;

  /// OpenGraph answers by the link asked about; other links get a 404.
  final previews = <String, Map<String, Object?>>{
    youTubeLink: {
      'og:title': 'What if the sun suddenly went out?',
      'og:site_name': 'YouTube',
      'og:image': 'mxc://x.example/yt-thumb',
      'og:image:width': 1280,
      'og:image:height': 720,
      'og:image:type': 'image/jpeg',
    },
    vimeoLink: {
      'og:title': 'The New Vimeo Player (You Know, For Videos)',
      'og:site_name': 'Vimeo',
      'og:image': 'mxc://x.example/vimeo-thumb',
      'og:image:width': 1280,
      'og:image:height': 720,
      'og:image:type': 'image/jpeg',
    },
    spotifyLink: {
      'og:title': 'Blue in Green',
      'og:description': 'Miles Davis · Kind of Blue · Song · 1959',
      'og:site_name': 'Spotify',
      'og:image': 'mxc://x.example/kind-of-blue',
      'og:image:width': 640,
      'og:image:height': 640,
      'og:image:type': 'image/jpeg',
    },
    appleMusicLink: {
      'og:title': 'Blue in Green by Miles Davis',
      'og:description': 'Song · 1959 · Duration 5:37',
      'og:site_name': 'Apple Music',
      'og:image': 'mxc://x.example/kind-of-blue',
      'og:image:width': 1200,
      'og:image:height': 630,
      'og:image:type': 'image/jpeg',
    },
    clipLink: {
      'og:title': 'Sunset over the bay, filmed from a drone',
      'og:site_name': 'Example News',
      'og:image': 'mxc://x.example/story',
      'og:image:width': 1200,
      'og:image:height': 630,
      'og:image:type': 'image/jpeg',
      'og:video': clipFile,
      'og:video:type': 'video/mp4',
      'og:video:width': 1280,
      'og:video:height': 720,
    },
    storyLink: {
      'og:title': 'The night the lights went out',
      'og:description': 'What happened next',
      'og:site_name': 'Example News',
      'og:image': 'mxc://x.example/story',
      'og:image:width': 1200,
      'og:image:height': 630,
      'og:image:type': 'image/jpeg',
    },
  };

  /// Pictures by media ID, served for both download and thumbnail.
  final media = <String, List<int>>{
    'yt-thumb': sunsetJpeg(1280, 720),
    'story': sunsetJpeg(1200, 630),
    'vimeo-thumb': sunsetJpeg(1280, 720),
    'kind-of-blue': sunsetJpeg(640, 640),
  };

  final requests = <Uri>[];

  void serve() {
    homeserver = Uri.parse('https://x.example');
    accessToken = 'token';
    httpClient = MockClient((request) async {
      requests.add(request.url);
      final path = request.url.path;
      if (path.endsWith('/versions')) {
        return _json(200, {
          'versions': ['v1.11'],
        });
      }
      if (path.endsWith('/media/preview_url')) {
        final answer = previews[request.url.queryParameters['url']];
        if (answer != null) return _json(200, answer);
        return _json(404, {'errcode': 'M_NOT_FOUND'});
      }
      final id = path.split('/').last;
      final bytes = media[id];
      if (bytes != null) return http.Response.bytes(bytes, 200);
      return _json(404, {'errcode': 'M_NOT_FOUND'});
    });
  }

  /// The links the homeserver was asked to preview.
  List<String> get previewLookups => [
    for (final url in requests)
      if (url.path.endsWith('/media/preview_url')) url.queryParameters['url']!,
  ];

  static http.Response _json(int status, Object body) => http.Response(
    jsonEncode(body),
    status,
    headers: {'content-type': 'application/json'},
  );
}

/// A warm gradient standing in for a video thumbnail.
List<int> sunsetJpeg(int width, int height) {
  final image = img.Image(width: width, height: height);
  for (var y = 0; y < height; y++) {
    for (var x = 0; x < width; x++) {
      final t = (x / width + y / height) / 2;
      image.setPixelRgb(
        x,
        y,
        (247 - 217 * t).round(),
        (183 - 156 * t).round(),
        (51 + 7 * t).round(),
      );
    }
  }
  return img.encodeJpg(image, quality: 80);
}

class _Matrix extends FakeMatrix {
  _Matrix(super.fakeClient, super.prefs);

  @override
  bool get isMultiAccount => false;
}

const _shortcuts = MethodChannel('im.fluffychat.flutter_shortcuts_new');

/// Sets up a fresh [LinkCardClient] with the platform channels a chat page
/// touches mocked. Returns the client.
Future<LinkCardClient> setUpLinkCards(String name) async {
  final client = await setUpFakeChatList<LinkCardClient>(
    name,
    create: (name, database) => LinkCardClient(name, database: database),
  );
  client.serve();
  clearServerLinkPreviewCache();
  await AppSettings.sendTypingNotifications.setItem(false);
  TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
    ..setMockMessageHandler(
      'dev.flutter.pigeon.wakelock_plus_platform_interface.WakelockPlusApi.toggle',
      (_) async => const StandardMessageCodec().encodeMessage(<Object?>[null]),
    )
    ..setMockMethodCallHandler(
      const MethodChannel(AndroidSpellCheckService.channelName),
      (_) async => const <Object?>[],
    )
    ..setMockMethodCallHandler(_shortcuts, (_) async => null);
  return client;
}

Future<void> tearDownLinkCards(LinkCardClient client) async {
  PlatformInfos.debugOperatingSystem = null;
  TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
    ..setMockMethodCallHandler(
      const MethodChannel(AndroidSpellCheckService.channelName),
      null,
    )
    ..setMockMethodCallHandler(_shortcuts, null);
  await AppSettings.sendTypingNotifications.setItem(true);
  await AppSettings.linkPreviews.setItem(true);
  tearDownFakeChatList(client);
}

/// A direct chat with Sam holding [messages], each as (body, own).
FakeChatListRoom linkCardChat(
  LinkCardClient client,
  String id,
  List<(String, bool)> messages, {
  DateTime? start,
}) {
  final room = addFakeChat(client, id, 'Sam', partner: '@sam:x');
  room.setState(
    StrippedStateEvent(
      type: EventTypes.RoomMember,
      content: {'membership': 'join', 'displayname': 'Me'},
      senderId: '@me:x',
      stateKey: '@me:x',
    ),
  );
  final first = start ?? DateTime(2026, 12, 5, 11, 7);
  var minute = 0;
  room.timelineEvents = [
    for (final (index, (body, own)) in messages.indexed)
      Event(
        content: {'msgtype': MessageTypes.Text, 'body': body},
        type: EventTypes.Message,
        eventId: '\$m$index',
        senderId: own ? '@me:x' : '@sam:x',
        originServerTs: first.add(Duration(minutes: 2 * minute++)),
        room: room,
      ),
  ];
  room.lastEvent = room.timelineEvents!.last;
  return room;
}

/// Runs the real async work (lookups, downloads, decoding) a few rounds.
Future<void> settleLinkCards(WidgetTester tester) async {
  for (var i = 0; i < 8; i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 50)),
    );
    await tester.pump(const Duration(milliseconds: 100));
  }
}

/// Pumps [room]'s chat page on an Android phone, 412 by 915 at 200%.
Future<void> pumpLinkCardChat(
  WidgetTester tester,
  LinkCardClient client,
  Room room, {
  Brightness brightness = Brightness.light,
  Key? boundaryKey,
}) async {
  const size = Size(412, 915);
  const dpr = 2.0;
  tester.view.physicalSize = size * dpr;
  tester.view.devicePixelRatio = dpr;
  addTearDown(tester.view.reset);
  PlatformInfos.debugOperatingSystem = 'android';
  final prefs = await SharedPreferences.getInstance();
  final router = GoRouter(
    routes: [
      GoRoute(
        path: '/',
        builder: (_, _) => ChatPage(roomId: room.id),
      ),
    ],
  );
  await tester.pumpWidget(
    RepaintBoundary(
      key: boundaryKey,
      child: Provider<MatrixState>.value(
        value: _Matrix(client, prefs),
        child: MaterialApp.router(
          debugShowCheckedModeBanner: false,
          localizationsDelegates: L10n.localizationsDelegates,
          supportedLocales: L10n.supportedLocales,
          routerConfig: router,
          builder: (context, child) => Theme(
            data: FluffyThemes.buildTheme(
              context,
              brightness,
              const Color(0xFF1A5AD7),
            ),
            child: child!,
          ),
        ),
      ),
    ),
  );
  await settleLinkCards(tester);
}

/// Unmounts the chat page and lets its timers run out.
Future<void> unpumpLinkCardChat(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox());
  await tester.pump(const Duration(seconds: 11));
}

/// Loads the app's fonts, so rendered PNGs show real text.
Future<void> loadLinkCardFonts() async {
  final loader = FontLoader('GoogleSansFlex');
  for (final weight in ['Regular', 'Medium', 'SemiBold', 'Bold']) {
    final file = File(
      'assets/fonts/google_sans_flex/GoogleSansFlex-$weight.ttf',
    );
    loader.addFont(Future.value(ByteData.sublistView(file.readAsBytesSync())));
  }
  await loader.load();
  final icons = File(
    '${File(Platform.resolvedExecutable).parent.parent.parent.path}'
    '/material_fonts/MaterialIcons-Regular.otf',
  );
  await (FontLoader('MaterialIcons')
        ..addFont(Future.value(ByteData.sublistView(icons.readAsBytesSync()))))
      .load();
}
