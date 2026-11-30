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

/// Records, in order, what the chat is shown and what is sent.
class _RecordingRoom extends Room {
  _RecordingRoom(Client client, this.log)
    : super(id: '!instant:example.com', client: client);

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
    log.add('send|$txid|${file.msgType}');
    return null;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Client client;
  late Directory folder;
  late List<String> log;
  final shown = <String, InstantPlaceholder>{};

  setUpAll(() async {
    client = await createSearchTestClient();
    folder = Directory.systemTemp.createTempSync('seam_instant');
  });
  tearDownAll(() => folder.deleteSync(recursive: true));

  setUp(() {
    log = [];
    shown.clear();
    showInstantPlaceholder = (room, txid, placeholder) async {
      shown[txid] = placeholder;
      log.add('show|$txid|${placeholder.msgType}');
    };
    removeSendingPlaceholder = (room, txid) async => log.add('remove|$txid');
  });

  XFile file(String name, String mimeType, {int size = 20}) {
    final file = File('${folder.path}/$name')
      ..writeAsBytesSync(Uint8List(size));
    return XFile(file.path, name: name, mimeType: mimeType);
  }

  testWidgets('every picture and video is in the chat before any is sent, '
      'under the txid it is then sent with', (tester) async {
    final room = _RecordingRoom(client, log);
    final frame = Uint8List.fromList([1, 2, 3]);
    await tester.runAsync(
      () => sendAttachments(
        room: room,
        files: [
          file('a.jpg', 'image/jpeg'),
          file('movie.mp4', 'video/mp4'),
          file('notes.txt', 'text/plain'),
        ],
        videoPoster: (_) async => null,
        composerFrame: (f) => f.name.endsWith('movie.mp4') ? frame : null,
      ),
    );
    final shows = log.where((l) => l.startsWith('show|')).toList();
    final sends = log.where((l) => l.startsWith('send|')).toList();
    expect(shows, hasLength(2), reason: 'a text file is no media bubble');
    expect(sends, hasLength(3));
    expect(
      log.indexOf(shows.last),
      lessThan(log.indexOf(sends.first)),
      reason: 'all bubbles first',
    );
    // Same txid through to the real event, once each, in order.
    final txids = [for (final s in shows) s.split('|')[1]];
    expect(sends.take(2).map((s) => s.split('|')[1]), txids);
    expect(shown[txids.last]!.frame, frame);
    expect(shown[txids.last]!.msgType, MessageTypes.Video);
    expect(shown[txids.first]!.name, endsWith('a.jpg'));
    expect(log.where((l) => l.startsWith('remove|')), isEmpty);
  });

  testWidgets('a file that cannot be read takes its bubble down and the '
      'others still go', (tester) async {
    final room = _RecordingRoom(client, log);
    Object? error;
    await tester.runAsync(
      () => sendAttachments(
        room: room,
        files: [
          XFile('${folder.path}/missing.jpg', mimeType: 'image/jpeg'),
          file('b.jpg', 'image/jpeg'),
        ],
        videoPoster: (_) async => null,
        onError: (e, _) => error = e,
      ),
    );
    expect(error, isNotNull);
    final shows = log.where((l) => l.startsWith('show|')).toList();
    expect(shows, hasLength(2));
    final removed = log.where((l) => l.startsWith('remove|')).toList();
    expect(removed, ['remove|${shows.first.split('|')[1]}']);
    expect(log.where((l) => l.startsWith('send|')), hasLength(1));
  });
}
