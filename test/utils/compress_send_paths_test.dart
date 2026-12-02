// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:cross_file/cross_file.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/utils/forward_content.dart';
import 'package:fluffychat/utils/localized_exception_extension.dart';
import 'package:fluffychat/utils/media_adaptation.dart';
import 'package:fluffychat/utils/media_compression.dart';
import 'package:fluffychat/utils/prepare_media.dart';
import 'package:fluffychat/utils/room_features.dart';
import 'package:fluffychat/utils/send_attachments.dart';
import 'package:fluffychat/utils/size_string.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:material_ui/material_ui.dart';
import 'package:matrix/matrix.dart';

import 'fake_media_compressor.dart';
import 'message_search/search_test_client.dart';

const _limit = 1000000;

/// A room that records what is sent through it instead of sending.
class _RecordingRoom extends Room {
  /// A room whose network accepts [roomLimit] bytes of a video or photo, or
  /// states no limits when [restricted] is false.
  _RecordingRoom(
    Client client, {
    int roomLimit = _limit,
    bool restricted = true,
  }) : super(id: '!compress:example.com', client: client) {
    if (!restricted) return;
    setState(
      StrippedStateEvent(
        type: RoomFeatures.eventType,
        content: {
          'file': {
            'm.video': {
              'mime_types': {'video/mp4': 2},
              'max_size': roomLimit,
            },
            'm.image': {
              'mime_types': {'image/jpeg': 2},
              'max_size': roomLimit,
            },
          },
        },
        senderId: '@bridge:x',
        stateKey: 'bridge',
      ),
    );
  }

  final files = <({MatrixFile file, String? txid})>[];
  final events = <Map<String, dynamic>>[];

  /// The most the homeserver takes in one upload, whatever it advertises:
  /// a bigger upload is refused with M_TOO_LARGE. No limit when null.
  int? refuseAbove;

  @override
  Future<String?> sendFileEvent(
    MatrixFile file, {
    String? txid,
    Event? inReplyTo,
    String? editEventId,
    int? shrinkImageMaxDimension,
    MatrixImageFile? thumbnail,
    Map<String, dynamic>? extraContent,
    String? threadRootEventId,
    String? threadLastEventId,
    bool displayPendingEvent = true,
  }) async {
    files.add((file: file, txid: txid));
    final refuseAbove = this.refuseAbove;
    if (refuseAbove != null && file.bytes.length > refuseAbove) {
      throw MatrixException.fromJson({
        'errcode': 'M_TOO_LARGE',
        'error': 'Upload request body is too large',
      });
    }
    return null;
  }

  @override
  Future<String?> sendEvent(
    Map<String, dynamic> content, {
    String type = EventTypes.Message,
    String? txid,
    Event? inReplyTo,
    String? editEventId,
    String? threadRootEventId,
    String? threadLastEventId,
    bool displayPendingEvent = true,
  }) async {
    events.add(content);
    return null;
  }
}

String _source(String path) => File(path).readAsStringSync();

/// matrix.org as a free account meets it: it advertises 1 GB and refuses an
/// upload over [takes] bytes with M_TOO_LARGE. The rest goes to the SDK's
/// fake homeserver.
class _RefusingServer extends http.BaseClient {
  _RefusingServer(this.takes);

  final int takes;
  final _inner = FakeMatrixApi();

  /// The size of every upload, in order.
  final uploads = <int>[];

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    final path = request.url.path;
    final Map<String, Object?> body;
    var status = 200;
    if (path.endsWith('/media/config')) {
      body = {'m.upload.size': 1073741824};
    } else if (request.method == 'POST' && path.endsWith('/media/v3/upload')) {
      final size = (await request.finalize().toBytes()).length;
      uploads.add(size);
      if (size > takes) {
        status = 413;
        body = {
          'errcode': 'M_TOO_LARGE',
          'error': 'Upload request body is too large',
        };
      } else {
        body = {
          'content_uri': 'mxc://fakeServer.notExisting/${uploads.length}',
        };
      }
    } else {
      return _inner.send(request);
    }
    return http.StreamedResponse(
      Stream.value(utf8.encode(jsonEncode(body))),
      status,
      headers: {'content-type': 'application/json'},
    );
  }
}

/// A compressor that runs [watch] as each video encode starts.
class _WatchingCompressor extends FakeMediaCompressor {
  _WatchingCompressor(this.watch) : super(videoSizes: [900000]);

  final Future<void> Function() watch;

  @override
  Future<MatrixVideoFile?> compressVideo(
    VideoCompressionRequest request,
  ) async {
    await watch();
    return super.compressVideo(request);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final realStatus = showSendStatus;
  final realInstant = showInstantPlaceholder;
  late Client client;
  late Directory folder;
  late FakeMediaCompressor compressor;
  late List<String> placeholders;
  late List<String> removed;
  late List<String> instants;
  late List<EventStatus> statuses;

  setUpAll(() async {
    client = await createSearchTestClient();
    folder = Directory.systemTemp.createTempSync('seam_compress_paths');
  });

  tearDownAll(() => folder.deleteSync(recursive: true));

  setUp(() {
    compressor = FakeMediaCompressor(videoSizes: [900000]);
    placeholders = [];
    removed = [];
    instants = [];
    showInstantPlaceholder = (room, txid, placeholder) async =>
        instants.add(txid);
    mediaCompressorOverride = compressor;
    serverUploadLimit = (client) async => null;
    showSendingPlaceholder = (room, txid, file, thumbnail) async {
      placeholders.add(txid);
    };
    removeSendingPlaceholder = (room, txid) async => removed.add(txid);
    statuses = [];
    showSendStatus = (room, txid, status) async => statuses.add(status);
  });

  tearDown(() {
    mediaCompressorOverride = null;
  });

  group('every send path goes through the shared function', () {
    test('no path calls adaptMediaForRoom itself', () {
      for (final path in [
        'lib/utils/send_attachments.dart',
        'lib/pages/chat/send_file_dialog.dart',
        'lib/pages/chat/input_bar.dart',
        'lib/utils/failed_send.dart',
        'lib/utils/forward_content.dart',
      ]) {
        final source = _source(path);
        expect(source, contains('prepareMediaForRoom('), reason: path);
        expect(source, isNot(contains('adaptMediaForRoom(')), reason: path);
      }
    });

    test('the composer, share, keyboard and forward paths reach them', () {
      // Composer attachments, share sheet and Direct Share, and the
      // keyboard's inserted media all stage files for sendAttachments.
      expect(_source('lib/pages/chat/chat.dart'), contains('sendAttachments('));
      expect(
        _source('lib/utils/new_chat/new_group.dart'),
        contains('sendAttachments('),
      );
      // Forwarded messages go through sendForwardedContent.
      expect(
        _source('lib/utils/new_chat/new_group.dart'),
        contains('sendForwardedContent('),
      );
      expect(
        _source('lib/utils/new_chat/new_group.dart'),
        isNot(contains('.sendEvent(content')),
      );
    });
  });

  group('sendAttachments (composer, share, keyboard media)', () {
    testWidgets('an over-limit video is compressed and sent under its txid', (
      tester,
    ) async {
      final room = _RecordingRoom(client);
      final big = File('${folder.path}/movie.mp4')
        ..writeAsBytesSync(Uint8List(1500000));
      await tester.runAsync(
        () => sendAttachments(
          room: room,
          files: [XFile(big.path, name: 'movie.mp4', mimeType: 'video/mp4')],
          videoPoster: (_) async => null,
        ),
      );
      expect(compressor.videoRequests, hasLength(1));
      expect(compressor.videoRequests.single.sourcePath, big.path);
      expect(room.files.single.file.bytes.length, 900000);
      // The bubble came up at send, so compression adds none of its own.
      expect(instants, [room.files.single.txid]);
      expect(placeholders, isEmpty);
      expect(removed, isEmpty);
    });

    testWidgets('a video under the limit is sent as it is, with no ring', (
      tester,
    ) async {
      final room = _RecordingRoom(client);
      final small = File('${folder.path}/small.mp4')
        ..writeAsBytesSync(Uint8List(500000));
      await tester.runAsync(
        () => sendAttachments(
          room: room,
          files: [XFile(small.path, name: 'small.mp4', mimeType: 'video/mp4')],
          videoPoster: (_) async => null,
        ),
      );
      expect(compressor.videoRequests, isEmpty);
      expect(room.files.single.file.bytes.length, 500000);
      expect(placeholders, isEmpty);
      expect(instants, [room.files.single.txid]);
    });

    testWidgets('a video that cannot be made to fit leaves nothing behind', (
      tester,
    ) async {
      final room = _RecordingRoom(client);
      mediaCompressorOverride = FakeMediaCompressor(fails: true);
      final big = File('${folder.path}/fail.mp4')
        ..writeAsBytesSync(Uint8List(1500000));
      Object? error;
      await tester.runAsync(
        () => sendAttachments(
          room: room,
          files: [XFile(big.path, name: 'fail.mp4', mimeType: 'video/mp4')],
          videoPoster: (_) async => null,
          onError: (e, _) => error = e,
        ),
      );
      expect(error, isA<FileTooBigForChatException>());
      expect(room.files, isEmpty);
      expect(instants, hasLength(1));
      expect(removed, instants);
    });
  });

  group('the homeserver upload limit', () {
    Future<_RecordingRoom> send(
      WidgetTester tester, {
      required int roomLimit,
      required int? serverLimit,
      bool restricted = true,
      required String name,
      required String mime,
      required int size,
    }) async {
      serverUploadLimit = (client) async => serverLimit;
      final room = _RecordingRoom(
        client,
        roomLimit: roomLimit,
        restricted: restricted,
      );
      final file = File('${folder.path}/$name')
        ..writeAsBytesSync(Uint8List(size));
      await tester.runAsync(
        () => sendAttachments(
          room: room,
          files: [XFile(file.path, name: name, mimeType: mime)],
          videoPoster: (_) async => null,
        ),
      );
      return room;
    }

    testWidgets('a network with a big limit on a server with a small one: '
        'the video is compressed to the server\'s', (tester) async {
      final room = await send(
        tester,
        roomLimit: 2000000000,
        serverLimit: 1000000,
        name: 'big.mp4',
        mime: 'video/mp4',
        size: 1500000,
      );
      expect(compressor.videoRequests, hasLength(1));
      expect(room.files.single.file.bytes.length, 900000);
    });

    testWidgets('and so is a photo', (tester) async {
      final room = await send(
        tester,
        roomLimit: 2000000000,
        serverLimit: 1000000,
        name: 'big.jpg',
        mime: 'image/jpeg',
        size: 1500000,
      );
      expect(compressor.imageRequests, hasLength(1));
      expect(room.files.single.file.bytes.length, lessThan(1000000));
    });

    testWidgets('a room that states no limits is held to the server\'s too', (
      tester,
    ) async {
      final room = await send(
        tester,
        roomLimit: 0,
        restricted: false,
        serverLimit: 1000000,
        name: 'plain.mp4',
        mime: 'video/mp4',
        size: 1500000,
      );
      expect(compressor.videoRequests, hasLength(1));
      expect(room.files.single.file.bytes.length, 900000);
    });

    testWidgets('the network\'s smaller limit still wins over a big server', (
      tester,
    ) async {
      final room = await send(
        tester,
        roomLimit: 1000000,
        serverLimit: 2000000000,
        name: 'room.mp4',
        mime: 'video/mp4',
        size: 1500000,
      );
      expect(compressor.videoRequests, hasLength(1));
      expect(room.files.single.file.bytes.length, 900000);
    });

    testWidgets('a file under both limits is sent as it is', (tester) async {
      final room = await send(
        tester,
        roomLimit: 5000000,
        serverLimit: 5000000,
        name: 'small.mp4',
        mime: 'video/mp4',
        size: 1500000,
      );
      expect(compressor.videoRequests, isEmpty);
      expect(room.files.single.file.bytes.length, 1500000);
    });

    testWidgets('a server that does not say leaves things as they were', (
      tester,
    ) async {
      final room = await send(
        tester,
        roomLimit: 2000000000,
        serverLimit: null,
        name: 'free.mp4',
        mime: 'video/mp4',
        size: 1500000,
      );
      expect(compressor.videoRequests, isEmpty);
      expect(room.files.single.file.bytes.length, 1500000);
    });

    testWidgets('no limit anywhere: untouched', (tester) async {
      final room = await send(
        tester,
        roomLimit: 0,
        restricted: false,
        serverLimit: null,
        name: 'any.mp4',
        mime: 'video/mp4',
        size: 1500000,
      );
      expect(compressor.videoRequests, isEmpty);
      expect(room.files.single.file.bytes.length, 1500000);
    });
  });

  // matrix.org advertises 1 GB (m.upload.size) but takes 10 MB per file
  // from a free account, which it says only by refusing a bigger upload.
  group('a server that refuses an upload under the limit it advertises', () {
    const advertised = 1073741824;
    const takes = 10 * 1000 * 1000;

    /// Sends [name] of [size] bytes into a room with no limits of its own on
    /// a server that takes [refuseAbove] bytes, and returns the room with
    /// the error the user is shown, if any.
    Future<(_RecordingRoom, String?)> send(
      WidgetTester tester, {
      required String name,
      required String mime,
      required int size,
      int refuseAbove = takes,
    }) async {
      await tester.pumpWidget(
        const MaterialApp(
          localizationsDelegates: L10n.localizationsDelegates,
          supportedLocales: L10n.supportedLocales,
          home: SizedBox(),
        ),
      );
      serverUploadLimit = (client) async => advertised;
      final room = _RecordingRoom(client, restricted: false)
        ..refuseAbove = refuseAbove;
      final file = File('${folder.path}/$name')
        ..writeAsBytesSync(Uint8List(size));
      Object? error;
      await tester.runAsync(
        () => sendAttachments(
          room: room,
          files: [XFile(file.path, name: name, mimeType: mime)],
          videoPoster: (_) async => null,
          onError: (e, _) => error = e,
        ),
      );
      await tester.runAsync(() => Future<void>.delayed(Duration.zero));
      await tester.pumpAndSettle();
      return (
        room,
        error?.toLocalizedString(tester.element(find.byType(SizedBox))),
      );
    }

    List<int> sizes(_RecordingRoom room) => [
      for (final sent in room.files) sent.file.bytes.length,
    ];

    testWidgets('a phone video it refuses is compressed and sent once more, '
        'under the same message', (tester) async {
      // The clip of the bench log: 35738753 bytes, "sending as is".
      final (room, error) = await send(
        tester,
        name: 'clip.mp4',
        mime: 'video/mp4',
        size: 35738753,
      );
      expect(error, isNull);
      expect(sizes(room), [35738753, 900000]);
      expect(room.files.last.txid, room.files.first.txid);
      expect(compressor.videoRequests, hasLength(1));
      // Shown sending again while it is compressed, not "Not sent".
      expect(statuses, [EventStatus.sending]);
    });

    testWidgets('so is a photo, to what such a server takes', (tester) async {
      final (room, error) = await send(
        tester,
        name: 'photo.jpg',
        mime: 'image/jpeg',
        size: 15000000,
      );
      expect(error, isNull);
      expect(sizes(room), [15000000, 10]);
      expect(
        compressor.imageRequests.single.maxBytes,
        lessThanOrEqualTo(takes),
      );
    });

    testWidgets('a file that cannot be made smaller is not uploaded again, '
        'and the message names the server', (tester) async {
      final (room, error) = await send(
        tester,
        name: 'report.pdf',
        mime: 'application/pdf',
        size: 12000000,
      );
      expect(sizes(room), [12000000]);
      expect(compressor.videoRequests, isEmpty);
      expect(compressor.imageRequests, isEmpty);
      expect(error, contains('fakeServer.notExisting'));
      expect(error, contains(formatSize(12000000)));
      expect(statuses, isEmpty, reason: 'it stays failed');
    });

    testWidgets('a video refused again once smaller is not tried a third '
        'time', (tester) async {
      final (room, error) = await send(
        tester,
        name: 'twice.mp4',
        mime: 'video/mp4',
        size: 35738753,
        refuseAbove: 100,
      );
      expect(sizes(room), [35738753, 900000]);
      expect(error, contains('fakeServer.notExisting'));
      expect(error, contains(formatSize(900000)));
    });

    testWidgets('through the SDK: the failed message is shown sending again, '
        'caption and all, and then sent', (tester) async {
      showSendStatus = realStatus;
      showInstantPlaceholder = realInstant;
      serverUploadLimit = (client) async => advertised;
      final server = _RefusingServer(takes);
      final client = await tester.runAsync(
        () => createSearchTestClient(httpClient: server),
      );
      addTearDown(() => tester.runAsync(client!.dispose));
      const roomId = '!1234:fakeServer.notExisting';
      final room =
          client!.getRoomById(roomId) ?? Room(id: roomId, client: client);
      if (!client.rooms.contains(room)) client.rooms.add(room);
      Future<List<Event>> messages() => client.database.getEventList(room);
      final seen = <(EventStatus, String)>[];
      mediaCompressorOverride = _WatchingCompressor(() async {
        for (final event in await messages()) {
          seen.add((event.status, event.body));
        }
      });
      final clip = File('${folder.path}/sdk.mp4')
        ..writeAsBytesSync(Uint8List(35738753));
      Object? error;
      await tester.runAsync(
        () => sendAttachments(
          room: room,
          files: [XFile(clip.path, name: 'sdk.mp4', mimeType: 'video/mp4')],
          caption: 'Look at this',
          videoPoster: (_) async => null,
          onError: (e, _) => error = e,
        ),
      );

      expect(error, isNull);
      expect(server.uploads, [35738753, 900000]);
      expect(seen, [(EventStatus.sending, 'Look at this')]);
      final sent = (await tester.runAsync(messages))!.single;
      expect(sent.status.isSent, isTrue, reason: '${sent.status}');
      expect(sent.body, 'Look at this');
      // The second upload's: Uri keeps the host in lower case.
      expect(sent.content['url'], 'mxc://fakeserver.notexisting/2');
    });

    testWidgets('a video the compressor cannot shrink fails with the same '
        'message', (tester) async {
      mediaCompressorOverride = FakeMediaCompressor(fails: true);
      final (room, error) = await send(
        tester,
        name: 'stuck.mp4',
        mime: 'video/mp4',
        size: 35738753,
      );
      expect(sizes(room), [35738753]);
      expect(error, contains('fakeServer.notExisting'));
      expect(error, contains(formatSize(35738753)));
      expect(statuses, [EventStatus.sending, EventStatus.error]);
    });
  });

  group('forwarded media', () {
    Map<String, Object?> content(int size) => {
      'msgtype': MessageTypes.Video,
      'body': 'look at this',
      'filename': 'clip.mp4',
      'url': 'mxc://x/y',
      'info': {'mimetype': 'video/mp4', 'size': size},
    };

    test('a video over the limit is downloaded, compressed, sent', () async {
      final room = _RecordingRoom(client);
      downloadForwardedAttachment = (_) async => MatrixVideoFile(
        bytes: Uint8List(1500000),
        name: 'clip.mp4',
        mimeType: 'video/mp4',
        duration: 10000,
        width: 1280,
        height: 720,
      );
      await sendForwardedContent(room, content(1500000));
      expect(room.events, isEmpty);
      expect(room.files.single.file.bytes.length, 900000);
      expect(compressor.videoRequests, hasLength(1));
    });

    test('a video under the limit is forwarded as it is', () async {
      final room = _RecordingRoom(client);
      downloadForwardedAttachment = (_) => fail('must not download');
      await sendForwardedContent(room, content(500000));
      expect(room.files, isEmpty);
      expect(room.events.single['url'], 'mxc://x/y');
    });
  });
}
