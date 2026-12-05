// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:convert';
import 'dart:io';

import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/utils/client_download_content_extension.dart';
import 'package:fluffychat/utils/media_auth_http_client.dart';
import 'package:fluffychat/utils/video_file_cache.dart';
import 'package:fluffychat/widgets/mxc_image.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:matrix/matrix.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

final _jpeg = File('test/fixtures/pending_media/onigiri.jpg').readAsBytesSync();

/// A homeserver whose access tokens expire, as Synapse's do when the client
/// asked for a refresh token (5 minutes by default): media answers 401
/// M_UNKNOWN_TOKEN with `soft_logout` to any token but [valid].
class _Server {
  String valid = 'new';

  /// What the media requests carried, in order.
  final tokens = <String?>[];

  /// The next media answers, in place of the usual, when set.
  final failures = <http.Response>[];

  late final http.Client http_ = MockClient((request) async {
    final path = request.url.path;
    if (path.endsWith('/versions')) {
      return http.Response(
        jsonEncode({
          'versions': ['v1.11'],
        }),
        200,
      );
    }
    if (!path.contains('/media/')) return http.Response('{}', 404);
    final auth = request.headers['authorization'];
    tokens.add(auth?.replaceFirst('Bearer ', ''));
    if (failures.isNotEmpty) return failures.removeAt(0);
    if (auth != 'Bearer $valid') {
      return http.Response(
        jsonEncode({
          'errcode': 'M_UNKNOWN_TOKEN',
          'error': 'Access token has expired',
          'soft_logout': true,
        }),
        401,
      );
    }
    return http.Response.bytes(
      _jpeg,
      200,
      headers: {'content-type': 'image/jpeg'},
    );
  });
}

/// A client whose access token expires at [expiresAt], and whose soft logout
/// handler refreshes it to the server's valid one.
class _Client extends Client {
  _Client(
    super.clientName, {
    required super.database,
    required super.httpClient,
    required _Server server,
  }) : super(
         onSoftLogout: (client) async {
           if (failingRefreshes > 0) {
             failingRefreshes--;
             // As on a phone that has just lost its network.
             throw const SocketException('Failed host lookup');
           }
           refreshes++;
           client.accessToken = server.valid;
           (client as _Client).expiresAt = DateTime.now().add(
             const Duration(minutes: 5),
           );
         },
       );

  static int refreshes = 0;

  /// How many refreshes fail before they work again.
  static int failingRefreshes = 0;

  DateTime? expiresAt;

  @override
  DateTime? get accessTokenExpiresAt => expiresAt;
}

void main() {
  late _Server server;
  late _Client client;
  late Room room;

  setUp(() async {
    sqfliteFfiInit();
    server = _Server();
    _Client.refreshes = 0;
    _Client.failingRefreshes = 0;
    final database = await MatrixSdkDatabase.init(
      'media auth',
      database: await databaseFactoryFfi.openDatabase(':memory:'),
      sqfliteFactory: databaseFactoryFfi,
    );
    client = _Client(
      'media auth',
      database: database,
      // As the app builds it (see ClientManager.createClient).
      httpClient: MediaAuthHttpClient(server.http_, () => client),
      server: server,
    );
    client.homeserver = Uri.parse('https://hs.x');
    // Expired a minute ago: the sync loop has not refreshed it yet, as
    // after the app comes back from the background.
    client.accessToken = 'old';
    client.expiresAt = DateTime.now().subtract(const Duration(minutes: 1));
    room = Room(id: '!r:x', client: client);
  });

  Event picture({bool thumbnail = false}) => Event(
    content: {
      'msgtype': MessageTypes.Image,
      'body': 'a.jpg',
      'url': 'mxc://hs.x/full',
      'info': {
        'mimetype': 'image/jpeg',
        'size': _jpeg.length,
        'w': 1024,
        'h': 768,
        if (thumbnail) 'thumbnail_url': 'mxc://hs.x/thumb',
        if (thumbnail)
          'thumbnail_info': {'mimetype': 'image/jpeg', 'size': _jpeg.length},
      },
    },
    type: EventTypes.Message,
    eventId: '\$a',
    senderId: '@mia:x',
    originServerTs: DateTime(2026, 12),
    room: room,
  );

  Future<void> pumpImage(WidgetTester tester, Widget image) =>
      tester.pumpWidget(
        MaterialApp(
          localizationsDelegates: L10n.localizationsDelegates,
          supportedLocales: L10n.supportedLocales,
          home: Center(child: SizedBox(width: 200, height: 150, child: image)),
        ),
      );

  /// [run] until [done] holds, for at most [seconds] of app time. Each
  /// round gives the requests and decodes only 20 ms of real time, and a
  /// picture's decode takes real time that a cold start or a busy machine
  /// stretches, so a check that every picture is shown waits for that
  /// rather than for a fixed number of rounds.
  Future<void> runUntil(
    WidgetTester tester,
    bool Function() done, {
    int seconds = 10,
  }) async {
    for (var i = 0; i < seconds * 4 && !done(); i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pump(const Duration(milliseconds: 250));
    }
  }

  /// Lets requests answer and pictures decode for [seconds] of app time.
  Future<void> run(WidgetTester tester, {int seconds = 1}) =>
      runUntil(tester, () => false, seconds: seconds);

  bool shown(WidgetTester tester) => tester
      .widgetList<RawImage>(find.byType(RawImage))
      .any((raw) => raw.image != null);

  for (final (name, image) in <(String, Widget Function(Event))>[
    (
      'a thumbnail in a chat',
      (event) => MxcImage(event: event, width: 200, height: 150),
    ),
    (
      'a picture in the viewer',
      (event) => MxcImage(event: event, isThumbnail: false),
    ),
  ]) {
    testWidgets('$name that met an expired token loads once the token is '
        'refreshed', (tester) async {
      // The refreshes before the request and after its 401 fail.
      _Client.failingRefreshes = 2;
      await pumpImage(tester, image(picture(thumbnail: true)));
      await run(tester);
      expect(server.tokens, ['old'], reason: 'it met the expired token');
      expect(shown(tester), isFalse);

      // The sync loop refreshes the token, as it does before its next sync,
      // once the network is back.
      await tester.runAsync(client.ensureNotSoftLoggedOut);
      expect(client.accessToken, 'new');

      await run(tester, seconds: 40);
      expect(shown(tester), isTrue, reason: 'it tried again and loaded');
      expect(server.tokens.last, 'new');
    });
  }

  testWidgets('a link preview\'s picture that met an expired token loads '
      'once the token is refreshed', (tester) async {
    _Client.failingRefreshes = 2;
    await pumpImage(
      tester,
      MxcImage(
        uri: Uri.parse('mxc://hs.x/preview'),
        client: client,
        width: 200,
        height: 150,
      ),
    );
    await run(tester);
    expect(server.tokens, ['old']);
    await tester.runAsync(client.ensureNotSoftLoggedOut);
    await run(tester, seconds: 40);
    expect(shown(tester), isTrue);
  });

  group('the app\'s HTTP client', () {
    testWidgets('refreshes an expired token once before the pictures that '
        'need it ask for them', (tester) async {
      await pumpImage(
        tester,
        Column(
          children: [
            for (var i = 0; i < 6; i++)
              MxcImage(
                key: ValueKey(i),
                uri: Uri.parse('mxc://hs.x/tile$i'),
                client: client,
                width: 20,
                height: 20,
              ),
          ],
        ),
      );
      Iterable<RawImage> decoded() => tester
          .widgetList<RawImage>(find.byType(RawImage))
          .where((raw) => raw.image != null);
      await runUntil(tester, () => decoded().length == 6);
      expect(_Client.refreshes, 1);
      expect(server.tokens, List.filled(6, 'new'));
      expect(decoded(), hasLength(6));
    });

    testWidgets('refreshes and asks again when the server refuses a token '
        'that had not expired', (tester) async {
      // Revoked early: the client still thinks it good for 4 minutes.
      client.expiresAt = DateTime.now().add(const Duration(minutes: 4));
      final from = Logs().outputEvents.length;
      await pumpImage(tester, MxcImage(event: picture(), isThumbnail: false));
      await run(tester);
      expect(server.tokens, ['old', 'new']);
      expect(_Client.refreshes, 1);
      expect(shown(tester), isTrue);
      expect(
        Logs().outputEvents.skip(from).map((e) => e.title),
        contains('Media download: 401 M_UNKNOWN_TOKEN, refreshing the token'),
      );
    });

    test('a video, an avatar and a notification picture go out with a '
        'fresh token', () async {
      VideoFileCache.debugDirectory = await Directory.systemTemp.createTemp(
        'media auth',
      );
      addTearDown(() => VideoFileCache.debugDirectory = null);
      final video = Event(
        content: {
          'msgtype': MessageTypes.Video,
          'body': 'a.mp4',
          'url': 'mxc://hs.x/video',
          'info': {'mimetype': 'video/mp4', 'size': _jpeg.length},
        },
        type: EventTypes.Message,
        eventId: '\$video',
        senderId: '@mia:x',
        originServerTs: DateTime(2026, 12),
        room: room,
      );
      final file = await VideoFileCache.fetch(video);
      expect(file.lengthSync(), _jpeg.length);
      final avatar = await client.downloadMxcCached(
        Uri.parse('mxc://hs.x/avatar'),
        width: 64,
        height: 64,
        isThumbnail: true,
        rounded: true,
      );
      expect(avatar, isNotEmpty);
      expect(server.tokens, ['new', 'new']);
      expect(_Client.refreshes, 1);
    });

    testWidgets('logs a failed media request with its status', (tester) async {
      client.accessToken = 'new';
      client.expiresAt = DateTime.now().add(const Duration(minutes: 5));
      server.failures.add(http.Response('<html>502</html>', 502));
      final from = Logs().outputEvents.length;
      await pumpImage(
        tester,
        MxcImage(event: picture(), width: 200, height: 150),
      );
      await run(tester, seconds: 5);
      expect(shown(tester), isTrue);
      expect([
        for (final e in Logs().outputEvents.skip(from))
          if (e.level == Level.warning) e.title,
      ], contains('Media download failed: HTTP 502'));
    });
  });

  testWidgets('a picture the server cannot give for a while loads once it '
      'can, and one that never comes offers to try again', (tester) async {
    client.accessToken = 'new';
    client.expiresAt = DateTime.now().add(const Duration(minutes: 5));
    // Cloudflare in front of the homeserver answers an outage with a page,
    // not a Matrix error.
    server.failures.addAll([
      http.Response('<html>502 Bad Gateway</html>', 502),
      http.Response('<html>502 Bad Gateway</html>', 502),
    ]);
    await pumpImage(
      tester,
      MxcImage(event: picture(), width: 200, height: 150),
    );
    await run(tester, seconds: 40);
    expect(shown(tester), isTrue, reason: 'tried again until it came');

    // Down for good: no endless spinner, a way to try again.
    final down = http.Response('<html>502 Bad Gateway</html>', 502);
    server.failures.addAll(List.filled(20, down));
    await pumpImage(tester, const SizedBox());
    await pumpImage(
      tester,
      MxcImage(
        key: const ValueKey('second'),
        event: picture()..content['url'] = 'mxc://hs.x/other',
        width: 200,
        height: 150,
      ),
    );
    await run(tester, seconds: 120);
    expect(shown(tester), isFalse);
    expect(find.byType(CircularProgressIndicator), findsNothing);
    expect(find.bySemanticsLabel('Try again'), findsOneWidget);
    server.failures.clear();
    await tester.tap(find.bySemanticsLabel('Try again'));
    await run(tester, seconds: 2);
    expect(shown(tester), isTrue);
  });
}
