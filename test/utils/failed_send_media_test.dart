// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

// ignore_for_file: depend_on_referenced_packages

import 'dart:io';
import 'dart:typed_data';

import 'package:fluffychat/utils/failed_send.dart';
import 'package:fluffychat/utils/media_adaptation.dart';
import 'package:fluffychat/utils/prepare_media.dart';
import 'package:fluffychat/utils/room_features.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:matrix/matrix.dart';
import 'package:matrix/src/models/timeline_chunk.dart';

import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'fake_media_compressor.dart';

/// A room that records what is sent through it instead of sending.
class _TargetRoom extends Room {
  final events = <(String, Map<String, dynamic>)>[];
  final files =
      <({MatrixFile file, Map<String, dynamic>? extra, Event? reply})>[];
  final known = <String, Event>{};

  _TargetRoom(String id, Client client) : super(id: id, client: client);

  @override
  Future<Event?> getEventById(String eventId) async => known[eventId];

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
    events.add((type, content));
    return '\$sent';
  }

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
    files.add((file: file, extra: extraContent, reply: inReplyTo));
    return '\$sentfile';
  }

  void limit(Map<String, Object?> file) => setState(
    StrippedStateEvent(
      type: RoomFeatures.eventType,
      content: {'file': file},
      senderId: '@bridge:x',
      stateKey: 'bridge',
    ),
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Client client;
  late Room room;

  setUpAll(() async {
    // A client on the SDK's fake homeserver with a place to keep the files
    // of unsent messages, as the app has.
    final files = Directory.systemTemp.createTempSync('failed_send_files');
    addTearDown(() => files.deleteSync(recursive: true));
    client = Client(
      'Failed Send Test',
      httpClient: FakeMatrixApi(),
      database: await MatrixSdkDatabase.init(
        'Failed Send Test',
        database: await databaseFactoryFfi.openDatabase(
          inMemoryDatabasePath,
          options: OpenDatabaseOptions(singleInstance: false),
        ),
        sqfliteFactory: databaseFactoryFfi,
        fileStorageLocation: files.uri,
        deleteFilesAfterDuration: const Duration(days: 1),
      ),
    );
    await client.init(
      newHomeserver: Uri.parse('https://fakeserver.notexisting'),
      newDeviceID: 'ABCD1234',
      newDeviceName: 'Failed Send Test',
      newToken: '1234',
      newUserID: '@test:fakeServer.notExisting',
    );
    client.backgroundSync = false;
    room = client.rooms.firstWhere((room) => !room.isSpace);
  });

  Event failed(
    Map<String, Object?> content, {
    String id = '\$failed',
    Map<String, Object?>? unsigned,
  }) => Event(
    content: content,
    type: EventTypes.Message,
    eventId: id,
    senderId: client.userID!,
    originServerTs: DateTime(2026, 11, 20),
    status: EventStatus.error,
    room: room,
    unsigned: {'transaction_id': id, ...?unsigned},
  );

  Future<void> store(Event event, {Uint8List? bytes}) async {
    await client.database.storeEventUpdate(
      room.id,
      event,
      EventUpdateType.timeline,
      client,
    );
    if (bytes != null) {
      await client.database.storeFile(
        Uri(scheme: 'cache', host: 'file', path: event.transactionId),
        bytes,
        DateTime.now().millisecondsSinceEpoch,
      );
    }
  }

  Future<bool> exists(Event event) async =>
      await client.database.getEventById(event.eventId, room) != null;

  Timeline timelineOf(Event event) => Timeline(
    room: room,
    chunk: TimelineChunk(events: [event]),
  );

  group('a failed photo or video', () {
    testWidgets('whose upload completed is sent on without uploading again, '
        'caption kept, and the failed copy is cancelled', (tester) async {
      await tester.runAsync(() async {
        final event = failed({
          'msgtype': MessageTypes.Image,
          'body': 'Look at this',
          'filename': 'cat.jpg',
          'url': 'mxc://example.org/cat',
          'info': {'mimetype': 'image/jpeg', 'size': 3},
        });
        await store(event);
        final target = _TargetRoom('!other:x', client);
        await FailedSend.resendVia(event, target, timelineOf(event));
        expect(target.files, isEmpty);
        expect(target.events, hasLength(1));
        final content = target.events.single.$2;
        expect(content['url'], 'mxc://example.org/cat');
        expect(content['body'], 'Look at this');
        expect(content['filename'], 'cat.jpg');
        expect(await exists(event), isFalse);
      });
    });

    testWidgets('whose upload failed is uploaded again from the local file, '
        'caption kept, and the failed copy is cancelled', (tester) async {
      await tester.runAsync(() async {
        final event = failed(
          {
            'msgtype': MessageTypes.Video,
            'body': 'Watch this',
            'filename': 'clip.mp4',
            'info': {'mimetype': 'video/mp4', 'size': 4, 'w': 640, 'h': 480},
          },
          id: 'txid-video',
          unsigned: {
            'extra_content': {'body': 'Watch this'},
          },
        );
        final bytes = Uint8List.fromList([1, 2, 3, 4]);
        await store(event, bytes: bytes);
        final target = _TargetRoom('!other:x', client);
        await FailedSend.resendVia(event, target, timelineOf(event));
        expect(target.events, isEmpty);
        final sent = target.files.single;
        expect(sent.file, isA<MatrixVideoFile>());
        expect(sent.file.bytes, bytes);
        expect(sent.file.name, 'clip.mp4');
        expect(sent.extra, {'body': 'Watch this'});
        expect(await exists(event), isFalse);
      });
    });

    testWidgets('over the target limit is compressed to fit and sent', (
      tester,
    ) async {
      await tester.runAsync(() async {
        final event = failed({
          'msgtype': MessageTypes.Video,
          'body': 'big.mp4',
          'filename': 'big.mp4',
          'info': {
            'mimetype': 'video/mp4',
            'size': 1500000,
            'w': 1280,
            'h': 720,
            'duration': 10000,
          },
        }, id: 'txid-compress');
        await store(event, bytes: Uint8List(1500000));
        final target = _TargetRoom('!sms:x', client)
          ..limit({
            'm.video': {
              'mime_types': {'video/mp4': CapabilityLevel.full},
              'max_size': 1000000,
            },
          });
        final compressor = FakeMediaCompressor(videoSizes: [900000]);
        mediaCompressorOverride = compressor;
        showSendingPlaceholder = (_, _, _, _) async {};
        addTearDown(() => mediaCompressorOverride = null);
        await FailedSend.resendVia(event, target, timelineOf(event));
        expect(compressor.videoRequests, hasLength(1));
        expect(target.files.single.file.bytes.length, 900000);
        expect(await exists(event), isFalse);
      });
    });

    testWidgets('goes with its caption as a text message after it where the '
        'target takes no caption on media', (tester) async {
      await tester.runAsync(() async {
        final event = failed(
          {
            'msgtype': MessageTypes.Image,
            'body': 'Look at this',
            'filename': 'cat.jpg',
            'info': {'mimetype': 'image/jpeg', 'size': 3},
          },
          id: 'txid-caption',
          unsigned: {
            'extra_content': {'body': 'Look at this'},
          },
        );
        await store(event, bytes: Uint8List.fromList([1, 2, 3]));
        final target = _TargetRoom('!sms:x', client)
          ..limit({
            'm.image': {
              'mime_types': {'image/*': CapabilityLevel.full},
              'caption': CapabilityLevel.dropped,
            },
          });
        await FailedSend.resendVia(event, target, timelineOf(event));
        expect(target.files.single.extra, isNull);
        expect(target.events.single.$2['body'], 'Look at this');
        expect(target.events.single.$2['msgtype'], MessageTypes.Text);
        expect(await exists(event), isFalse);
      });
    });

    testWidgets('over the target limit is not sent and stays failed', (
      tester,
    ) async {
      await tester.runAsync(() async {
        final event = failed({
          'msgtype': MessageTypes.Image,
          'body': 'cat.jpg',
          'filename': 'cat.jpg',
          'info': {'mimetype': 'image/jpeg', 'size': 3},
        }, id: 'txid-big');
        await store(event, bytes: Uint8List.fromList([1, 2, 3]));
        final target = _TargetRoom('!sms:x', client)
          ..limit({
            'm.image': {
              'mime_types': {'image/*': CapabilityLevel.full},
              'max_size': 2,
            },
          });
        await expectLater(
          FailedSend.resendVia(event, target, timelineOf(event)),
          throwsA(isA<FileTooBigForChatException>()),
        );
        expect(target.files, isEmpty);
        expect(await exists(event), isTrue);
      });
    });

    testWidgets('with no file left and no upload is not sent and stays', (
      tester,
    ) async {
      await tester.runAsync(() async {
        final event = failed({
          'msgtype': MessageTypes.Image,
          'body': 'cat.jpg',
          'filename': 'cat.jpg',
        }, id: 'txid-gone');
        await store(event);
        final target = _TargetRoom('!other:x', client);
        await expectLater(
          FailedSend.resendVia(event, target, timelineOf(event)),
          throwsA(isA<Exception>()),
        );
        expect(target.files, isEmpty);
        expect(target.events, isEmpty);
        expect(await exists(event), isTrue);
      });
    });
  });

  group('a failed reply', () {
    Map<String, Object?> reply(String to) => {
      'msgtype': MessageTypes.Text,
      'body': 'Agreed',
      'm.relates_to': {
        'm.in_reply_to': {'event_id': to},
      },
    };

    testWidgets('loses its relation where the target lacks the replied-to '
        'message', (tester) async {
      await tester.runAsync(() async {
        final event = failed(reply('\$elsewhere'), id: 'txid-reply');
        await store(event);
        final target = _TargetRoom('!other:x', client);
        await FailedSend.resendVia(event, target, timelineOf(event));
        final content = target.events.single.$2;
        expect(content['body'], 'Agreed');
        expect(content.containsKey('m.relates_to'), isFalse);
        expect(await exists(event), isFalse);
      });
    });

    testWidgets('keeps its relation where the target has the replied-to '
        'message', (tester) async {
      await tester.runAsync(() async {
        final event = failed(reply('\$here'), id: 'txid-reply2');
        await store(event);
        final target = _TargetRoom('!other:x', client);
        target.known['\$here'] = failed({'msgtype': 'm.text', 'body': 'x'});
        await FailedSend.resendVia(event, target, timelineOf(event));
        expect(target.events.single.$2['m.relates_to'], isNotNull);
      });
    });
  });

  group('what can move to another network', () {
    test('media, voice messages, replies and stickers can', () {
      for (final content in [
        {'msgtype': MessageTypes.Image, 'body': 'a'},
        {'msgtype': MessageTypes.Audio, 'body': 'a'},
        {'msgtype': MessageTypes.File, 'body': 'a'},
        {
          'msgtype': MessageTypes.Text,
          'body': 'a',
          'm.relates_to': {
            'm.in_reply_to': {'event_id': '\$x'},
          },
        },
      ]) {
        expect(FailedSend.canMoveToOtherRoom(failed(content)), isTrue);
      }
    });

    test('an edit cannot', () {
      expect(
        FailedSend.canMoveToOtherRoom(
          failed({
            'msgtype': MessageTypes.Text,
            'body': '* a',
            'm.new_content': {'msgtype': MessageTypes.Text, 'body': 'a'},
            'm.relates_to': {
              'rel_type': RelationshipTypes.edit,
              'event_id': '\$x',
            },
          }),
        ),
        isFalse,
      );
    });
  });
}
