// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:io';
import 'dart:typed_data';

import 'package:cross_file/cross_file.dart';
import 'package:fluffychat/utils/forward_content.dart';
import 'package:fluffychat/utils/media_adaptation.dart';
import 'package:fluffychat/utils/prepare_media.dart';
import 'package:fluffychat/utils/room_features.dart';
import 'package:fluffychat/utils/send_attachments.dart';
import 'package:flutter_test/flutter_test.dart';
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

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Client client;
  late Directory folder;
  late FakeMediaCompressor compressor;
  late List<String> placeholders;
  late List<String> removed;
  late List<String> instants;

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
