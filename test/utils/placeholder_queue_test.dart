// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:io';
import 'dart:typed_data';

import 'package:cross_file/cross_file.dart';
import 'package:fluffychat/utils/prepare_media.dart';
import 'package:fluffychat/utils/send_attachments.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:matrix/matrix.dart';

import 'message_search/search_test_client.dart';

/// A room that never finishes sending, so the sends stay running.
class _SlowRoom extends Room {
  _SlowRoom(Client client) : super(id: '!slow:example.com', client: client);

  final started = <String?>[];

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
    started.add(txid);
    return null;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Client client;
  late Room room;
  late Directory folder;

  setUpAll(() async {
    client = await createSearchTestClient();
    room = client.rooms.firstWhere((room) => !room.isSpace);
    folder = Directory.systemTemp.createTempSync('seam_queue');
  });
  tearDownAll(() => folder.deleteSync(recursive: true));

  /// The event as the chat builds it again from the database on re-entry:
  /// the SDK's constructor marks a sending message older than
  /// `sendTimelineEventTimeout` that is not in the room's sending queue as
  /// failed.
  Event reload(String txid, {Duration age = const Duration(minutes: 3)}) {
    // The constructor only marks an event when the room has a last event.
    room.lastEvent ??= Event(
      content: {'msgtype': 'm.text', 'body': 'hi'},
      type: EventTypes.Message,
      eventId: r'$last',
      senderId: client.userID!,
      originServerTs: DateTime.now(),
      room: room,
    );
    return Event.fromMatrixEvent(
      MatrixEvent(
        content: {
          'msgtype': MessageTypes.Video,
          'body': 'clip.mp4',
          'filename': 'clip.mp4',
        },
        type: EventTypes.Message,
        eventId: txid,
        senderId: client.userID!,
        originServerTs: DateTime.now().subtract(age),
        unsigned: {
          messageSendingStatusKey: EventStatus.sending.intValue,
          'transaction_id': txid,
        },
      ),
      room,
    );
  }

  const placeholder = InstantPlaceholder(
    msgType: MessageTypes.Video,
    mimeType: 'video/mp4',
    name: 'clip.mp4',
  );

  /// What the chat then shows for [txid]: the SDK writes its verdict to the
  /// database and the open timelines, which the next load reads.
  Future<EventStatus?> afterReload(String txid) async {
    reload(txid);
    await Future<void>.delayed(const Duration(milliseconds: 200));
    return (await room.getEventById(txid))?.status;
  }

  testWidgets('without a live send behind it the SDK fails a sending '
      'message older than its timeout when it is built again', (tester) async {
    final status = await tester.runAsync(() async {
      // Stored as sending, as the placeholder is.
      await showSendingBubble(room, 'txn-orphan', placeholder);
      room.sendingQueueEventsByTxId.remove('txn-orphan');
      return afterReload('txn-orphan');
    });
    expect(status, EventStatus.error);
  });

  testWidgets('a placeholder is in the sending queue while its send runs, '
      'so building it again keeps it sending', (tester) async {
    final status = await tester.runAsync(() async {
      await showSendingBubble(room, 'txn-live', placeholder);
      expect(room.sendingQueueEventsByTxId, contains('txn-live'));
      return afterReload('txn-live');
    });
    expect(status, EventStatus.sending);
    await tester.runAsync(() => removeSendingBubble(room, 'txn-live'));
    expect(room.sendingQueueEventsByTxId, isNot(contains('txn-live')));
  });

  testWidgets('every queued clip is held through the whole send and the '
      'queue is empty afterwards', (tester) async {
    final slow = _SlowRoom(client);
    final files = [
      for (final name in ['one.mp4', 'two.mp4'])
        XFile(
          (File('${folder.path}/$name')..writeAsBytesSync(Uint8List(20))).path,
          mimeType: 'video/mp4',
        ),
    ];
    await tester.runAsync(
      () => sendAttachments(
        room: slow,
        files: files,
        caption: 'This is a test',
        videoPoster: (_) async => null,
      ),
    );
    expect(slow.started, hasLength(2));
    expect(slow.sendingQueueEventsByTxId, isEmpty, reason: 'released at end');
  });
}
