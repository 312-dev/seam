// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:io';
import 'dart:typed_data';

import 'package:fluffychat/utils/early_media_picker.dart';
import 'package:fluffychat/utils/pending_pick.dart';
import 'package:fluffychat/utils/prepare_media.dart';
import 'package:fluffychat/utils/send_attachments.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:matrix/matrix.dart';

import 'fake_early_media_picker.dart';
import 'message_search/search_test_client.dart';

class _Room extends Room {
  _Room(Client client, this.log)
    : super(id: '!pick:example.com', client: client);

  final List<String> log;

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
    log.add('send|$txid|${file.bytes.length}');
    return null;
  }
}

PickedMedia _media(String id, String name, String mime) =>
    PickedMedia(id: id, uri: 'content://media/$id', name: name, mimeType: mime);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Client client;
  late Directory folder;
  late List<String> log;
  final frame = Uint8List.fromList([9, 9, 9]);

  setUpAll(() async {
    client = await createSearchTestClient();
    folder = Directory.systemTemp.createTempSync('seam_pending_pick');
  });
  tearDownAll(() => folder.deleteSync(recursive: true));

  setUp(() {
    log = [];
    showInstantPlaceholder = (room, txid, p) async =>
        log.add('show|$txid|${p.msgType}');
    removeSendingPlaceholder = (room, txid) async => log.add('remove|$txid');
  });

  String copied(String name, int size) {
    final file = File('${folder.path}/$name')
      ..writeAsBytesSync(Uint8List(size));
    return file.path;
  }

  test('a picked file shows its frame and progress, then is ready', () async {
    final picker = FakeEarlyMediaPicker(frame: frame);
    final file = PendingPickFile(_media('1', 'a.jpg', 'image/jpeg'), picker)
      ..start();
    await pumpEventQueue();
    expect(file.frame, frame);
    expect(file.isReady, isFalse);
    expect(file.path, isEmpty);
    picker.progress['1']!(50, 100);
    expect(file.progress.value, 0.5);
    picker.finish('1', copied('a.jpg', 3));
    final ready = await file.ready;
    expect(ready.path, endsWith('a.jpg'));
    expect(file.isReady, isTrue);
    expect(file.path, ready.path);
  });

  test('cancelling stops the copy and fails the wait', () async {
    final picker = FakeEarlyMediaPicker();
    final file = PendingPickFile(_media('2', 'b.mp4', 'video/mp4'), picker)
      ..start();
    cancelStaged(file);
    await expectLater(file.ready, throwsA(isA<PickCancelled>()));
    expect(picker.cancelled, ['2']);
    // A finished copy of a tile that goes is deleted...
    final done = PendingPickFile(_media('3', 'c.jpg', 'image/jpeg'), picker)
      ..start();
    picker.finish('3', copied('c.jpg', 1));
    await done.ready;
    cancelStaged(done);
    expect(picker.cancelled, ['2', '3']);
    // ...but never one a send has taken over.
    final sending = PendingPickFile(_media('9', 'd.jpg', 'image/jpeg'), picker)
      ..start();
    picker.finish('9', copied('d.jpg', 1));
    await sending.ready;
    markStagedSending(sending);
    cancelStaged(sending);
    expect(picker.cancelled, ['2', '3']);
  });

  test('an unreadable item fails the wait without a crash', () async {
    final picker = FakeEarlyMediaPicker();
    final file = PendingPickFile(_media('4', 'cloud.mp4', 'video/mp4'), picker)
      ..start();
    picker.fail('4');
    await expectLater(file.ready, throwsA(isA<PickCopyFailed>()));
    expect(file.failed, isTrue);
  });

  testWidgets('sending while files copy shows the bubbles at once, in order, '
      'and sends each when its copy is done', (tester) async {
    final picker = FakeEarlyMediaPicker(frame: frame);
    final room = _Room(client, log);
    late List<String> shows;
    await tester.runAsync(() async {
      // Made in the real zone, whose timers and microtasks run here.
      final first = PendingPickFile(
        _media('5', 'one.jpg', 'image/jpeg'),
        picker,
      )..start();
      final second = PendingPickFile(
        _media('6', 'two.mp4', 'video/mp4'),
        picker,
      )..start();
      final sending = sendAttachments(
        room: room,
        files: [first, second],
        videoPoster: (_) async => null,
      );
      await Future<void>.delayed(const Duration(milliseconds: 200));
      // Both bubbles are up, from the tiles' frames; nothing sent yet.
      shows = log.where((l) => l.startsWith('show|')).toList();
      expect(shows, hasLength(2));
      expect(log.where((l) => l.startsWith('send|')), isEmpty);
      picker.finish('5', copied('one.jpg', 11));
      await Future<void>.delayed(const Duration(milliseconds: 100));
      picker.finish('6', copied('two.mp4', 22));
      await sending;
    });
    final sends = log.where((l) => l.startsWith('send|')).toList();
    expect(sends, hasLength(2));
    expect(
      sends.map((s) => s.split('|')[1]),
      shows.map((s) => s.split('|')[1]),
      reason: 'each under its own bubble, in order',
    );
    expect(sends.first.endsWith('|11'), isTrue);
    expect(log.where((l) => l.startsWith('remove|')), isEmpty);
    // Sent: their copies are deleted.
    expect(picker.cancelled, unorderedEquals(['5', '6']));
  });

  testWidgets('a copy that fails while sending takes its bubble down and '
      'the other file still goes', (tester) async {
    final picker = FakeEarlyMediaPicker(frame: frame);
    final room = _Room(client, log);
    Object? error;
    await tester.runAsync(() async {
      final bad = PendingPickFile(
        _media('7', 'cloud.jpg', 'image/jpeg'),
        picker,
      )..start();
      final good = PendingPickFile(_media('8', 'ok.jpg', 'image/jpeg'), picker)
        ..start();
      final sending = sendAttachments(
        room: room,
        files: [bad, good],
        videoPoster: (_) async => null,
        onError: (e, _) => error = e,
      );
      await Future<void>.delayed(const Duration(milliseconds: 100));
      picker.fail('7');
      await Future<void>.delayed(const Duration(milliseconds: 50));
      picker.finish('8', copied('ok.jpg', 5));
      await sending;
    });
    expect(error, isA<PickCopyFailed>());
    final shows = log.where((l) => l.startsWith('show|')).toList();
    expect(log.where((l) => l.startsWith('remove|')), [
      'remove|${shows.first.split('|')[1]}',
    ]);
    expect(log.where((l) => l.startsWith('send|')), hasLength(1));
    // Only the file that was sent loses its copy.
    expect(picker.cancelled, ['8']);
  });
}
