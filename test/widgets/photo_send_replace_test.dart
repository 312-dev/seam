// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

// ignore_for_file: depend_on_referenced_packages

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:fluffychat/config/themes.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pages/chat/chat.dart';
import 'package:fluffychat/pages/chat/events/media_caption.dart';
import 'package:fluffychat/pages/chat/events/message.dart';
import 'package:fluffychat/pages/chat/events/timeline_entry.dart';
import 'package:fluffychat/pages/chat/events/timeline_slot.dart';
import 'package:fluffychat/utils/message_effects.dart';
import 'package:fluffychat/utils/prepare_media.dart';
import 'package:fluffychat/widgets/matrix.dart';
import 'package:fluffychat/widgets/mxc_image.dart';
import 'package:flutter/rendering.dart';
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
        // A database file of its own: the in-memory one is shared by every
        // client in the process, so the second test would see the first's
        // messages.
        database: await databaseFactoryFfi.openDatabase(
          '${Directory.systemTemp.createTempSync('seam_photo_db').path}/db',
        ),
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

  Future<void> settle(WidgetTester tester, [int rounds = 8]) async {
    for (var i = 0; i < rounds; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)),
      );
      await tester.pump(const Duration(milliseconds: 200));
    }
  }

  /// One frame's picture of the chat's own messages: their keys, ids,
  /// statuses, whether each row kept its element, and where they sit.
  String frame(WidgetTester tester, Map<String, int> elements) {
    final out = <String>[];
    for (final e in find.byType(Message).evaluate()) {
      final event = (e.widget as Message).event;
      if (event.senderId != client.userID) continue;
      final key = TimelineEntries.keyOf(event);
      final id = identityHashCode(e);
      final kept = elements[key] == null || elements[key] == id;
      elements[key] = id;
      final rect = tester.getRect(find.byWidget(e.widget));
      out.add(
        '${event.messageType == MessageTypes.Text ? 'text' : 'photo'} '
        '${event.body.length > 8 ? event.body.substring(0, 8) : event.body} '
        '${event.status.name} '
        '${kept ? '' : 'REMOUNTED '}'
        'top=${rect.top.round()} bottom=${rect.bottom.round()}',
      );
    }
    return out.join(' | ');
  }

  Future<void> shot(WidgetTester tester, String name) async {
    final boundary = tester.renderObject<RenderRepaintBoundary>(
      find.byKey(const ValueKey('shot')),
    );
    await tester.runAsync(() async {
      final image = await boundary.toImage(pixelRatio: 1);
      final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
      Directory('build/photo_send').createSync(recursive: true);
      File(
        'build/photo_send/$name.png',
      ).writeAsBytesSync(bytes!.buffer.asUint8List());
      image.dispose();
    });
  }

  Future<void> openChat(WidgetTester tester) async {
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
      RepaintBoundary(
        key: const ValueKey('shot'),
        child: Provider<MatrixState>.value(
          value: _Matrix(client, prefs),
          child: MaterialApp.router(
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
  }

  Future<void> ownTexts(int n, {int agoSeconds = 120}) async {
    await client.handleSync(
      SyncUpdate(
        nextBatch: 'own',
        rooms: RoomsUpdate(
          join: {
            room.id: JoinedRoomUpdate(
              timeline: TimelineUpdate(
                events: [
                  for (var k = 0; k < n; k++)
                    MatrixEvent(
                      type: EventTypes.Message,
                      content: {'msgtype': 'm.text', 'body': 'Earlier text $k'},
                      senderId: client.userID!,
                      eventId: '\$own$k',
                      originServerTs: DateTime.now().subtract(
                        Duration(seconds: agoSeconds - k * 20),
                      ),
                    ),
                ],
              ),
            ),
          },
        ),
      ),
    );
  }

  /// What the server's sync brings for a send: the event with its
  /// transaction ID, under the ID the server gave it.
  Future<void> echo(String txid) async {
    final content = server.sent[txid]!;
    await client.handleSync(
      SyncUpdate(
        nextBatch: 'echo$txid',
        rooms: RoomsUpdate(
          join: {
            room.id: JoinedRoomUpdate(
              timeline: TimelineUpdate(
                events: [
                  MatrixEvent(
                    type: EventTypes.Message,
                    content: content,
                    senderId: client.userID!,
                    eventId: '\$sent-$txid',
                    originServerTs: DateTime.now(),
                    unsigned: {'transaction_id': txid},
                  ),
                ],
              ),
            ),
          },
        ),
      ),
    );
  }

  /// Sends a photo with a caption the way the composer does, in two steps a
  /// phone takes a while between: the instant bubble, then (once the file
  /// is read) the SDK's own echo under the same transaction ID. Returns
  /// the photo row's height when the instant bubble has settled, when the
  /// echo has settled, and every row's element identity across it all.
  Future<
    ({
      double settled,
      double afterEcho,
      bool captionAtBubble,
      Set<String> remounted,
    })
  >
  run(
    WidgetTester tester, {
    required bool captionOnBubble,
    required String name,
    int textsAgoSeconds = 120,
  }) async {
    await openChat(tester);
    await tester.runAsync(() => ownTexts(3, agoSeconds: textsAgoSeconds));
    await settle(tester);
    final elements = <String, int>{};
    final remounted = <String>{};
    double photoHeight() {
      for (final e in find.byType(Message).evaluate()) {
        final event = (e.widget as Message).event;
        if (event.messageType != MessageTypes.Image) continue;
        return tester.getRect(find.byWidget(e.widget)).height;
      }
      return 0;
    }

    void track() {
      final f = frame(tester, elements);
      if (f.contains('REMOUNTED')) remounted.add(f);
    }

    Future<void> frames(int n, String prefix, {int every = 6}) async {
      for (var i = 0; i < n; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 10)),
        );
        await tester.pump(const Duration(milliseconds: 16));
        track();
        if (i % every == 0) await shot(tester, '${name}_${prefix}_$i');
      }
    }

    track();
    const txid = 'txn-instant-1';
    const caption = 'A caption for the photo';
    await tester.runAsync(
      () => showSendingBubble(
        room,
        txid,
        InstantPlaceholder(
          msgType: MessageTypes.Image,
          mimeType: 'image/jpeg',
          name: 'a.jpg',
          width: 300,
          height: 400,
          caption: captionOnBubble ? room.formattedContent(caption) : null,
        ),
      ),
    );
    await frames(60, 'bubble');
    final settled = photoHeight();
    final captionAtBubble = find.byType(MediaCaption).evaluate().isNotEmpty;
    await tester.runAsync(
      () => room.sendFileEvent(
        MatrixImageFile(
          bytes: _jpeg(300, 400),
          name: 'a.jpg',
          mimeType: 'image/jpeg',
        ),
        txid: txid,
        extraContent: {
          for (final e in room.formattedContent(caption).entries)
            if (e.key != 'msgtype') e.key: e.value,
        },
      ),
    );
    await frames(60, 'echo');
    final afterEcho = photoHeight();
    // The server's own event, with its ID, replaces the echo.
    await tester.runAsync(() => echo(txid));
    await frames(40, 'server');
    return (
      settled: settled,
      afterEcho: afterEcho,
      captionAtBubble: captionAtBubble,
      remounted: remounted,
    );
  }

  testWidgets('without the caption on the instant bubble the row grows '
      'when the echo brings it', (tester) async {
    final r = await run(tester, captionOnBubble: false, name: 'before');
    // ignore: avoid_print
    print('BEFORE settled=${r.settled} afterEcho=${r.afterEcho}');
    expect(r.captionAtBubble, isFalse);
    expect(r.afterEcho - r.settled, greaterThan(60));
    expect(r.remounted, isEmpty, reason: 'the row is the same element');
  });

  testWidgets('with the caption on the instant bubble the row is whole from '
      'the start and does not change when the echo and the server event '
      'replace it', (tester) async {
    final r = await run(tester, captionOnBubble: true, name: 'after');
    // ignore: avoid_print
    print('AFTER settled=${r.settled} afterEcho=${r.afterEcho}');
    expect(r.captionAtBubble, isTrue);
    // Only the delivery mark's line opens under it, 20dp.
    expect(r.afterEcho - r.settled, lessThanOrEqualTo(24));
    expect(r.remounted, isEmpty);
  });

  testWidgets('photo and caption 8 minutes after the texts: the pause names '
      'its time', (tester) async {
    await run(
      tester,
      captionOnBubble: true,
      name: 'pause',
      textsAgoSeconds: 8 * 60 + 40,
    );
    // The pause row shows between the texts and the photo.
    // Ana's first message, the texts after the long gap, and the pause.
    expect(find.byType(TimelineDateSeparator), findsNWidgets(3));
  });

  /// A clip waiting its turn in a long send: its placeholder was put in the
  /// timeline three minutes ago, and the send loop behind it is alive.
  Future<void> longWaitingPlaceholder(String txid, {required bool live}) async {
    if (live) room.sendingQueueEventsByTxId.add(txid);
    await client.handleSync(
      SyncUpdate(
        nextBatch: 'wait$txid',
        rooms: RoomsUpdate(
          join: {
            room.id: JoinedRoomUpdate(
              timeline: TimelineUpdate(
                events: [
                  MatrixEvent(
                    type: EventTypes.Message,
                    content: {
                      'msgtype': MessageTypes.Video,
                      'body': 'This is a test blah blah',
                      'filename': 'clip.mp4',
                      'info': {'mimetype': 'video/mp4', 'w': 540, 'h': 960},
                    },
                    senderId: client.userID!,
                    eventId: txid,
                    originServerTs: DateTime.now().subtract(
                      const Duration(minutes: 3),
                    ),
                    unsigned: {
                      messageSendingStatusKey: EventStatus.sending.intValue,
                      'transaction_id': txid,
                    },
                  ),
                ],
              ),
            ),
          },
        ),
      ),
    );
  }

  for (final live in [false, true]) {
    testWidgets('leaving the chat and coming back while a clip waits for its '
        'turn: ${live ? 'its send is alive' : 'nothing behind it'}', (
      tester,
    ) async {
      await openChat(tester);
      await tester.runAsync(() async {
        room.lastEvent ??= (await room.getEventById(r'$hello'));
        await longWaitingPlaceholder('txn-wait', live: live);
      });
      await settle(tester);
      // Back to the list and in again.
      await tester.pumpWidget(const SizedBox());
      await tester.pump();
      await openChat(tester);
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 300)),
      );
      await settle(tester);
      final failed = find.textContaining('Not sent', findRichText: true);
      if (live) {
        expect(failed, findsNothing, reason: 'still sending, not failed');
      } else {
        expect(failed, findsWidgets, reason: 'the SDK fails an orphan');
      }
    });
  }
}
