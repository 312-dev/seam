// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:cross_file/cross_file.dart';
import 'package:fluffychat/utils/ordered_send.dart';
import 'package:fluffychat/utils/prepare_media.dart';
import 'package:fluffychat/utils/send_attachments.dart';
import 'package:fluffychat/utils/send_queue.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:matrix/matrix.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

/// A 1x1 PNG.
final _png = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg==',
);

/// A room that records the order messages reach the server in, instead of
/// sending them. A file's upload ([uploads]) can be held open ([hold]) and
/// let through ([release]); it then fails with what [failWith] gives for its
/// name, left failed as `Room.sendFileEvent` leaves it (its file cached for
/// a retry), or waits for its turn as the app's client makes it
/// ([awaitSendTurn]) and reaches the server, where it can be held again
/// ([holdSend]). A redaction is recorded as `redact:<id>`.
class _OrderRoom extends Room {
  _OrderRoom(Client client, String id) : super(id: id, client: client);

  /// What reached the server, in order: `file:<name>` and `text:<body>`.
  final log = <String>[];

  /// The files whose upload began, in order.
  final uploads = <String>[];
  final _held = <String, Completer<void>>{};
  final _sendHeld = <String, Completer<void>>{};
  final Map<String, Object> failWith = {};

  void hold(String name) => _held[name] = Completer<void>();
  void release(String name) => _held[name]!.complete();
  void holdSend(String name) => _sendHeld[name] = Completer<void>();
  void releaseSend(String name) => _sendHeld[name]!.complete();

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
    uploads.add(file.name);
    await _held[file.name]?.future;
    final error = failWith[file.name];
    if (error != null) {
      await client.database.storeFile(
        Uri(scheme: 'cache', host: 'file', path: txid),
        file.bytes,
        0,
      );
      await showSendStatus(this, txid!, EventStatus.error);
      throw error;
    }
    await awaitSendTurn();
    await _sendHeld[file.name]?.future;
    log.add('file:${file.name}');
    return '\$${file.name}';
  }

  @override
  Future<String?> redactEvent(
    String eventId, {
    String? reason,
    String? txid,
    bool redactAllEdits = false,
  }) async {
    log.add('redact:$eventId');
    return '\$redaction';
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
    log.add('text:${content['body']}');
    return '\$${content['body']}';
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Client client;
  late Directory folder;
  final showBubble = showInstantPlaceholder;
  // The transaction ID each photo's bubble was shown under, by file name.
  final bubbles = <String, String>{};

  setUpAll(() async {
    folder = Directory.systemTemp.createTempSync('seam_send_order');
    // A client on the SDK's fake homeserver with a place to keep the files
    // of unsent messages, as the app has, so a failed one can be retried.
    final files = Directory('${folder.path}/files')..createSync();
    client = Client(
      'Send Order Test',
      httpClient: FakeMatrixApi(),
      database: await MatrixSdkDatabase.init(
        'Send Order Test',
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
      newDeviceName: 'Send Order Test',
      newToken: '1234',
      newUserID: '@test:fakeServer.notExisting',
    );
    client.backgroundSync = false;
  });

  setUp(() {
    bubbles.clear();
    showInstantPlaceholder = (room, txid, placeholder) {
      // XFile's name keeps the folder on some hosts.
      bubbles[placeholder.name.split(RegExp(r'[/\\]')).last] = txid;
      return showBubble(room, txid, placeholder);
    };
  });

  tearDown(() {
    showInstantPlaceholder = showBubble;
    SendQueue.clock = DateTime.now;
  });

  tearDownAll(() => folder.deleteSync(recursive: true));

  /// A new room object for each test, so no queue carries over, standing
  /// for a room the client has, so the messages it shows are stored.
  _OrderRoom newRoom() =>
      _OrderRoom(client, client.rooms.firstWhere((room) => !room.isSpace).id);

  /// The message [txid] as stored on this device; null once removed.
  Future<Event?> stored(Room room, String txid) =>
      client.database.getEventById(txid, room);

  Future<EventStatus?> statusOf(Room room, String txid) async =>
      (await stored(room, txid))?.status;

  XFile photo(String name) {
    final file = File('${folder.path}/$name')..writeAsBytesSync(_png);
    return XFile(file.path, name: name, mimeType: 'image/png');
  }

  Map<String, Object?> text(String body) => {
    'msgtype': MessageTypes.Text,
    'body': body,
  };

  /// Lets the sends under way run until each waits on something.
  Future<void> settle() async {
    for (var i = 0; i < 20; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }
  }

  test(
    'a text sent while photos upload reaches the server after them',
    () async {
      final room = newRoom()
        ..hold('a.png')
        ..hold('b.png');
      final photos = sendAttachments(
        room: room,
        files: [photo('a.png'), photo('b.png')],
      );
      await settle();
      final typed = sendMessageInOrder(room, text('after the photos'));
      await settle();
      room.release('a.png');
      await settle();
      room.release('b.png');
      await photos;
      await typed;
      expect(room.log, ['file:a.png', 'file:b.png', 'text:after the photos']);
    },
  );

  test('a text sent more than the window after a stuck upload is not held '
      'by it', () async {
    final room = newRoom()..hold('a.png');
    final photos = sendAttachments(room: room, files: [photo('a.png')]);
    await settle();
    SendQueue.clock = () => DateTime.now().add(const Duration(minutes: 3));
    await sendMessageInOrder(room, text('much later'));
    expect(room.log, ['text:much later']);
    room.release('a.png');
    await photos;
    expect(room.log, ['text:much later', 'file:a.png']);
  });

  test('a photo refused for good stays failed and the rest go on', () async {
    final room = newRoom()
      ..hold('a.png')
      ..failWith['a.png'] = MatrixException(
        http.Response(
          jsonEncode({'errcode': 'M_FORBIDDEN', 'error': 'Not allowed'}),
          403,
        ),
      );
    final photos = sendAttachments(
      room: room,
      files: [photo('a.png'), photo('b.png')],
    );
    await settle();
    final typed = sendMessageInOrder(room, text('next'));
    await settle();
    expect(room.log, isEmpty);
    room.release('a.png');
    await photos;
    await typed;
    expect(room.log, ['file:b.png', 'text:next']);
    expect(await statusOf(room, bubbles['a.png']!), EventStatus.error);
  });

  test('a photo failing on the connection fails the rest of its cluster '
      'unsent, and a message after the cluster still goes', () async {
    final room = newRoom()
      ..hold('a.png')
      ..failWith['a.png'] = const SocketException('Network is unreachable');
    final photos = sendAttachments(
      room: room,
      files: [photo('a.png'), photo('b.png')],
    );
    await settle();
    final typed = sendMessageInOrder(room, text('held'), txid: 'txn-held');
    await settle();
    room.release('a.png');
    await photos;
    await typed;
    expect(room.log, isEmpty);
    for (final txid in [bubbles['a.png']!, bubbles['b.png']!, 'txn-held']) {
      expect(await statusOf(room, txid), EventStatus.error, reason: txid);
    }
    await sendMessageInOrder(room, text('after the cluster'));
    expect(room.log, ['text:after the cluster']);
  });

  test('failed messages tried again reach the server in the order they '
      'were tried, each after the one before it', () async {
    final room = newRoom()
      ..hold('a.png')
      ..failWith['a.png'] = const SocketException('Network is unreachable');
    final photos = sendAttachments(room: room, files: [photo('a.png')]);
    await settle();
    final first = sendMessageInOrder(room, text('one'), txid: 'txn-one');
    final second = sendMessageInOrder(room, text('two'), txid: 'txn-two');
    await settle();
    room.release('a.png');
    await photos;
    await first;
    await second;
    expect(room.log, isEmpty);

    room
      ..failWith.clear()
      ..hold('a.png');
    // Tapped: two, then the photo, then one.
    final tapped = [
      for (final txid in ['txn-two', bubbles['a.png']!, 'txn-one'])
        (await stored(room, txid))!,
    ];
    expect(tapped.map((e) => e.status), everyElement(EventStatus.error));
    final retries = [for (final event in tapped) retryInQueue(event)];
    await settle();
    // The photo waits for its upload, and one, tapped after it, waits too.
    expect(room.log, ['text:two']);
    expect(isQueuedToSend((await stored(room, 'txn-one'))!), isTrue);
    room.release('a.png');
    await Future.wait(retries);
    expect(room.log, ['text:two', 'file:a.png', 'text:one']);
  });

  test('a retry goes on past a photo whose file is gone', () async {
    final room = newRoom()
      ..hold('a.png')
      ..failWith['a.png'] = const SocketException('Network is unreachable');
    final photos = sendAttachments(room: room, files: [photo('a.png')]);
    await settle();
    final typed = sendMessageInOrder(room, text('one'), txid: 'txn-one');
    await settle();
    room.release('a.png');
    await photos;
    await typed;
    final tapped = [
      for (final txid in [bubbles['a.png']!, 'txn-one'])
        (await stored(room, txid))!,
    ];
    // Cleared from the cache, as the app's cleanup does with old files.
    await client.database.deleteFile(
      Uri(scheme: 'cache', host: 'file', path: bubbles['a.png']),
    );
    room.failWith.clear();
    await Future.wait([for (final event in tapped) retryInQueue(event)]);
    expect(room.log, ['text:one']);
    expect(await stored(room, bubbles['a.png']!), isNull);
  });

  test('a queued text cancelled is never sent', () async {
    final room = newRoom()..hold('a.png');
    final photos = sendAttachments(room: room, files: [photo('a.png')]);
    await settle();
    final typed = sendMessageInOrder(room, text('oops'), txid: 'txn-oops');
    await settle();
    final queued = (await stored(room, 'txn-oops'))!;
    expect(isQueuedToSend(queued), isTrue);
    expect(canCancelSending(queued), isTrue);
    await cancelSending(queued);
    expect(await typed, isNull);
    expect(await stored(room, 'txn-oops'), isNull);
    room.release('a.png');
    await photos;
    expect(room.log, ['file:a.png']);
  });

  test('a queued photo cancelled is never uploaded and the text after it '
      'still waits for the photo before', () async {
    final room = newRoom()..hold('a.png');
    final photos = sendAttachments(
      room: room,
      files: [photo('a.png'), photo('b.png')],
    );
    await settle();
    final typed = sendMessageInOrder(room, text('after'));
    await settle();
    final b = (await stored(room, bubbles['b.png']!))!;
    expect(canCancelSending(b), isTrue);
    await cancelSending(b);
    expect(room.log, isEmpty);
    room.release('a.png');
    await photos;
    await typed;
    expect(room.log, ['file:a.png', 'text:after']);
  });

  test('a photo cancelled while it uploads is never sent', () async {
    final room = newRoom()..hold('a.png');
    final photos = sendAttachments(room: room, files: [photo('a.png')]);
    await settle();
    final a = (await stored(room, bubbles['a.png']!))!;
    expect(canCancelSending(a), isTrue);
    await cancelSending(a);
    // Asked once: the upload under way cannot be stopped.
    expect(canCancelSending(a), isFalse);
    room.release('a.png');
    await photos;
    expect(room.log, isEmpty);
    expect(await stored(room, bubbles['a.png']!), isNull);
  });

  test('a photo cancelled once its event is on its way is taken back once '
      'sent', () async {
    final room = newRoom()..holdSend('a.png');
    final photos = sendAttachments(room: room, files: [photo('a.png')]);
    await settle();
    await cancelSending((await stored(room, bubbles['a.png']!))!);
    room.releaseSend('a.png');
    await photos;
    expect(room.log, ['file:a.png', 'redact:\$a.png']);
  });

  test(
    'two photos upload at once and their events still go in order',
    () async {
      final room = newRoom()
        ..hold('a.png')
        ..hold('b.png');
      final photos = sendAttachments(
        room: room,
        files: [photo('a.png'), photo('b.png'), photo('c.png')],
      );
      await settle();
      // Two at a time: the third waits for a lane.
      expect(room.uploads, ['a.png', 'b.png']);
      room.release('b.png');
      await settle();
      // Uploaded first, it still waits for the photo before it.
      expect(room.log, isEmpty);
      room.release('a.png');
      await photos;
      expect(room.uploads, ['a.png', 'b.png', 'c.png']);
      expect(room.log, ['file:a.png', 'file:b.png', 'file:c.png']);
    },
  );

  test('errors that may pass are told from refusals', () {
    expect(isTemporarySendFailure(const SocketException('down')), isTrue);
    expect(isTemporarySendFailure(TimeoutException('slow')), isTrue);
    expect(isTemporarySendFailure(http.ClientException('reset')), isTrue);
    MatrixException matrix(String code, int status) => MatrixException(
      http.Response(jsonEncode({'errcode': code, 'error': ''}), status),
    );
    expect(isTemporarySendFailure(matrix('M_LIMIT_EXCEEDED', 429)), isTrue);
    expect(isTemporarySendFailure(matrix('M_UNKNOWN', 502)), isTrue);
    expect(isTemporarySendFailure(matrix('M_FORBIDDEN', 403)), isFalse);
    expect(isTemporarySendFailure(matrix('M_TOO_LARGE', 413)), isFalse);
    expect(isTemporarySendFailure(const FormatException('bad file')), isFalse);
    expect(
      outcomeOfUnsent(client, client.sendTimelineEventTimeout),
      SendOutcome.failedTemporarily,
    );
    expect(
      outcomeOfUnsent(client, const Duration(milliseconds: 200)),
      SendOutcome.failed,
    );
  });
}
