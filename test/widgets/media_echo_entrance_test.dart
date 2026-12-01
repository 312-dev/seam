// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

// ignore_for_file: depend_on_referenced_packages

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:cross_file/cross_file.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pages/chat/chat.dart';
import 'package:fluffychat/pages/chat/events/image_bubble.dart';
import 'package:fluffychat/pages/chat/events/message.dart';
import 'package:fluffychat/pages/chat/events/video_player.dart';
import 'package:fluffychat/pages/chat/status_mark.dart';
import 'package:fluffychat/utils/send_attachments.dart';
import 'package:fluffychat/widgets/matrix.dart';
import 'package:fluffychat/widgets/mxc_image.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:http/http.dart' as http;
import 'package:image/image.dart' as img;
import 'package:material_ui/material_ui.dart';
import 'package:matrix/matrix.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import '../pages/chat_list/chat_list_fakes.dart';

/// A homeserver for sending: uploads get an mxc URI, events get an ID made
/// from their transaction, downloads serve what was uploaded. Anything
/// else goes to the SDK's fake server.
class _Server extends http.BaseClient {
  final _api = FakeMatrixApi();
  final media = <String, List<int>>{};
  final sent = <String, Map<String, Object?>>{};
  var _next = 0;

  /// How long an upload takes, so a send is on screen for a while.
  Duration uploadDelay = Duration.zero;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    final path = request.url.path;
    http.StreamedResponse json(Object body) => http.StreamedResponse(
      Stream.value(utf8.encode(jsonEncode(body))),
      200,
      headers: {'content-type': 'application/json'},
    );
    if (path.contains('/upload')) {
      final bytes = await request.finalize().toBytes();
      await Future<void>.delayed(uploadDelay);
      final id = 'm${_next++}';
      media[id] = bytes;
      return json({'content_uri': 'mxc://fakeServer.notExisting/$id'});
    }
    if (path.contains('/download/')) {
      final bytes = media[path.split('/').last] ?? const <int>[];
      return http.StreamedResponse(Stream.value(bytes), 200);
    }
    if (path.endsWith('/messages')) {
      return json({'chunk': <Object>[], 'start': 'old'});
    }
    if (request.method == 'PUT' && path.contains('/send/m.room.message/')) {
      final txid = Uri.decodeComponent(path.split('/').last);
      final body = await request.finalize().bytesToString();
      sent[txid] = jsonDecode(body) as Map<String, Object?>;
      return json({'event_id': '\$sent-$txid'});
    }
    return _api.send(request);
  }
}

class _Matrix extends FakeMatrix {
  _Matrix(super.fakeClient, super.prefs);

  @override
  bool get isMultiAccount => false;
}

Uint8List _jpeg(int w, int h) => img.encodeJpg(img.Image(width: w, height: h));

/// An animated GIF of noise, which is large and slow to make a thumbnail of.
Uint8List _noiseGif(int w, int h, int frames) {
  final random = Random(7);
  img.Image noise() {
    final frame = img.Image(width: w, height: h);
    for (final pixel in frame) {
      pixel.setRgb(
        random.nextInt(256),
        random.nextInt(256),
        random.nextInt(256),
      );
    }
    return frame;
  }

  final first = noise();
  for (var i = 1; i < frames; i++) {
    first.addFrame(noise());
  }
  return img.encodeGif(first);
}

void main() {
  late Client client;
  late _Server server;
  late Room room;
  late Directory folder;

  setUp(() async {
    // The app's settings, as the chat list tests set them.
    final fake = await setUpFakeChatList('multi media settings');
    tearDownFakeChatList(fake);
    sqfliteFfiInit();
    server = _Server();
    client = Client(
      'multi media send',
      httpClient: server,
      database: await MatrixSdkDatabase.init(
        'multi media send',
        database: await databaseFactoryFfi.openDatabase(inMemoryDatabasePath),
        sqfliteFactory: databaseFactoryFfi,
      ),
    );
    await client.init(
      newHomeserver: Uri.parse('https://fakeserver.notexisting'),
      newDeviceID: 'ABCD1234',
      newDeviceName: 'multi media send',
      newToken: '1234',
      newUserID: '@test:fakeServer.notExisting',
    );
    client.backgroundSync = false;
    // A plain, unencrypted room with the user in it, as a bridge portal is.
    const roomId = '!imessage:fakeServer.notExisting';
    await client.handleSync(
      SyncUpdate(
        nextBatch: 'room',
        rooms: RoomsUpdate(
          join: {
            roomId: JoinedRoomUpdate(
              state: [
                MatrixEvent(
                  type: EventTypes.RoomCreate,
                  content: {},
                  senderId: client.userID!,
                  stateKey: '',
                  eventId: r'$create',
                  originServerTs: DateTime(2026),
                ),
                MatrixEvent(
                  type: EventTypes.RoomMember,
                  content: {'membership': 'join'},
                  senderId: client.userID!,
                  stateKey: client.userID,
                  eventId: r'$me',
                  originServerTs: DateTime(2026),
                ),
                MatrixEvent(
                  type: EventTypes.RoomMember,
                  content: {'membership': 'join', 'displayname': 'Ana'},
                  senderId: '@imessage_ana:fakeServer.notExisting',
                  stateKey: '@imessage_ana:fakeServer.notExisting',
                  eventId: r'$ana',
                  originServerTs: DateTime(2026),
                ),
              ],
              timeline: TimelineUpdate(
                events: [
                  MatrixEvent(
                    type: EventTypes.Message,
                    content: {'msgtype': 'm.text', 'body': 'Send them over'},
                    senderId: '@imessage_ana:fakeServer.notExisting',
                    eventId: r'$hello',
                    originServerTs: DateTime(2026),
                  ),
                ],
                prevBatch: 'old',
              ),
            ),
          },
        ),
      ),
    );
    room = client.getRoomById(roomId)!;
    folder = Directory.systemTemp.createTempSync('seam_multi_media');
    // The chat's sounds have no plugin here; without an answer their
    // errors would fail every test.
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('com.ryanheise.just_audio.methods'),
          (_) async => <String, Object?>{},
        );
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMessageHandler(
          'dev.flutter.pigeon.wakelock_plus_platform_interface.WakelockPlusApi.toggle',
          (_) async =>
              const StandardMessageCodec().encodeMessage(<Object?>[null]),
        );
  });

  tearDown(() {
    MxcImage.clearCache(room.id);
    folder.deleteSync(recursive: true);
  });

  XFile file(String name, Uint8List bytes, String mime) {
    final f = File('${folder.path}/$name')..writeAsBytesSync(bytes);
    return XFile(f.path, name: name, mimeType: mime);
  }

  Future<void> settle(WidgetTester tester, [int rounds = 8]) async {
    for (var i = 0; i < rounds; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)),
      );
      await tester.pump(const Duration(milliseconds: 200));
    }
  }

  /// The user's own picture and video messages that stand on screen as
  /// their status line alone: the sending mark with no picture above it.
  List<String> markOnly(WidgetTester tester) {
    final out = <String>[];
    for (final e in find.byType(Message).evaluate()) {
      final event = (e.widget as Message).event;
      if (event.senderId != client.userID ||
          !{
            MessageTypes.Image,
            MessageTypes.Video,
          }.contains(event.messageType)) {
        continue;
      }
      bool has(Type type) => find
          .descendant(of: find.byWidget(e.widget), matching: find.byType(type))
          .evaluate()
          .isNotEmpty;
      if (has(StatusMark) && !has(ImageBubble) && !has(EventVideoPlayer)) {
        out.add('${event.messageType} ${event.status.name}: mark alone');
      }
    }
    return out;
  }

  testWidgets('a picture being sent never shows as its sending mark alone', (
    tester,
  ) async {
    server.uploadDelay = const Duration(milliseconds: 300);
    tester.view.physicalSize = const Size(412 * 2.625, 2400);
    tester.view.devicePixelRatio = 2.625;
    addTearDown(tester.view.reset);
    final prefs = await SharedPreferences.getInstance();
    final router = GoRouter(
      initialLocation: '/chat',
      routes: [
        GoRoute(
          path: '/chat',
          builder: (_, _) => ChatPage(roomId: room.id),
        ),
      ],
    );
    await tester.pumpWidget(
      Provider<MatrixState>.value(
        value: _Matrix(client, prefs),
        child: MaterialApp.router(
          localizationsDelegates: L10n.localizationsDelegates,
          supportedLocales: L10n.supportedLocales,
          routerConfig: router,
        ),
      ),
    );
    for (var i = 0; i < 8; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)),
      );
      await tester.pump(const Duration(milliseconds: 200));
    }

    var done = false;
    await tester.runAsync(() async {
      sendAttachments(
        room: room,
        files: [
          file('a.gif', _noiseGif(480, 480, 8), 'image/gif'),
          file('b.gif', _noiseGif(450, 450, 2), 'image/gif'),
        ],
      ).whenComplete(() => done = true);
    });
    final seen = <String>{};
    var shown = 0;
    for (var i = 0; i < 400 && (!done || i < 20); i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
      await tester.pump(const Duration(milliseconds: 16));
      seen.addAll(markOnly(tester));
      if (find.byType(ImageBubble).evaluate().isNotEmpty) shown++;
    }
    // Let the entrances and the rings' delays run out.
    await tester.pump(const Duration(seconds: 1));
    expect(done, isTrue, reason: 'the send finished');
    expect(shown, greaterThan(0), reason: 'the pictures were on screen');
    expect(seen, isEmpty, reason: 'while the pictures came in');
  });
}
