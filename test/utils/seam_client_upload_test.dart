// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:typed_data';

import 'package:fluffychat/utils/ordered_send.dart';
import 'package:fluffychat/utils/seam_client.dart';
import 'package:fluffychat/utils/send_queue.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:matrix/matrix.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

/// The app's client holds an upload run ahead of its turn in the send queue
/// until the turn comes, which is what keeps a file's event in queue order
/// while it uploads beside the one before it (docs/send-order.md).
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late SeamClient client;
  late Room room;

  setUpAll(() async {
    client = SeamClient(
      'Seam Client Upload Test',
      httpClient: FakeMatrixApi(),
      database: await MatrixSdkDatabase.init(
        'Seam Client Upload Test',
        database: await databaseFactoryFfi.openDatabase(
          inMemoryDatabasePath,
          options: OpenDatabaseOptions(singleInstance: false),
        ),
        sqfliteFactory: databaseFactoryFfi,
      ),
    );
    await client.init(
      newHomeserver: Uri.parse('https://fakeserver.notexisting'),
      newDeviceID: 'ABCD1234',
      newDeviceName: 'Seam Client Upload Test',
      newToken: '1234',
      newUserID: '@test:fakeServer.notExisting',
    );
    client.backgroundSync = false;
    room = client.rooms.firstWhere((room) => !room.isSpace);
  });

  Future<Uri> upload() =>
      client.uploadContent(Uint8List(4), filename: 'file.jpeg');

  test('an upload ahead of its turn ends only once the turn comes', () async {
    final queue = SendQueue.of(room);
    final first = queue.enqueue('first');
    final second = queue.enqueue('second');
    var uploaded = false;
    final upload2 = runAheadOfTurn(second, upload)
      ..then((_) => uploaded = true).ignore();
    await Future<void>.delayed(const Duration(milliseconds: 200));
    expect(uploaded, isFalse);
    queue.finish(first, SendOutcome.sent);
    await upload2;
    expect(second.sendingSince, isNotNull);
  });

  test(
    'an upload whose message was cancelled meanwhile is not let through',
    () async {
      final queue = SendQueue.of(room);
      final first = queue.enqueue('one');
      final second = queue.enqueue('two');
      final upload2 = runAheadOfTurn(second, upload);
      queue.cancel('two');
      await expectLater(
        upload2,
        throwsA(
          isA<SendHeldException>().having(
            (e) => e.turn,
            'turn',
            SendTurn.cancelled,
          ),
        ),
      );
      queue.finish(first, SendOutcome.sent);
    },
  );

  test('an upload outside the queue is not held', () async {
    expect(await upload(), isA<Uri>());
  });
}
