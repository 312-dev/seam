// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:cross_file/cross_file.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/utils/prepare_media.dart';
import 'package:fluffychat/utils/send_attachments.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:matrix/matrix.dart';

import 'message_search/search_test_client.dart';

/// A room whose first upload waits for [release], so a test can look at
/// the screen while files are on their way.
class _SlowRoom extends Room {
  _SlowRoom(Client client) : super(id: '!slow:example.com', client: client);

  final uploading = Completer<void>();
  final release = Completer<void>();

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
    if (!uploading.isCompleted) uploading.complete();
    await release.future;
    return null;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Client client;
  late Directory folder;

  setUpAll(() async {
    client = await createSearchTestClient();
    folder = Directory.systemTemp.createTempSync('seam_no_exit_notice');
  });
  tearDownAll(() => folder.deleteSync(recursive: true));

  setUp(() {
    showInstantPlaceholder = (room, txid, placeholder) async {};
    removeSendingPlaceholder = (room, txid) async {};
  });

  // Plain files: no image to decode, no instant bubble; the notice did not
  // depend on the kind of file.
  XFile document(String name) {
    final file = File('${folder.path}/$name')..writeAsBytesSync(Uint8List(20));
    return XFile(file.path, name: name, mimeType: 'application/pdf');
  }

  testWidgets('files on their way show no notice asking to stay in the app', (
    tester,
  ) async {
    await tester.pumpWidget(
      const MaterialApp(
        localizationsDelegates: L10n.localizationsDelegates,
        supportedLocales: L10n.supportedLocales,
        home: Scaffold(body: SizedBox()),
      ),
    );
    // The translations load before the page is built.
    await tester.pumpAndSettle();
    final context = tester.element(find.byType(Scaffold));
    final room = _SlowRoom(client);
    var done = false;
    await tester.runAsync(() async {
      sendAttachments(
        room: room,
        files: [document('a.pdf'), document('b.pdf')],
        scaffoldMessenger: ScaffoldMessenger.of(context),
        l10n: L10n.of(context),
        videoPoster: (_) async => null,
      ).whenComplete(() => done = true);
    });
    for (var i = 0; i < 200 && !room.uploading.isCompleted; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
      await tester.pump(const Duration(milliseconds: 16));
    }
    await tester.pump(const Duration(milliseconds: 300));
    // Read while the upload waits, checked once it is let go, so a failing
    // check does not leave the send hanging.
    final uploading = room.uploading.isCompleted;
    final notices = find.textContaining('do not exit').evaluate().length;
    final snackBars = find.byType(SnackBar).evaluate().length;

    room.release.complete();
    for (var i = 0; i < 200 && !done; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
      await tester.pump(const Duration(milliseconds: 16));
    }
    // A loading snackbar's spinner never settles; take it down.
    ScaffoldMessenger.of(context).clearSnackBars();
    await tester.pump(const Duration(seconds: 1));

    expect(uploading, isTrue, reason: 'looked while a file was uploading');
    expect(done, isTrue, reason: 'the send finished');
    expect(notices, 0, reason: 'a notice asking not to leave the app');
    expect(snackBars, 0);
  });

  test('no screen or string asks the user to stay while files send', () {
    for (final path in [
      'lib/utils/send_attachments.dart',
      'lib/pages/chat/send_file_dialog.dart',
      'lib/l10n/intl_en.arb',
    ]) {
      expect(
        File(path).readAsStringSync(),
        isNot(contains('sendingFilesDoNotExit')),
        reason: path,
      );
    }
  });
}
