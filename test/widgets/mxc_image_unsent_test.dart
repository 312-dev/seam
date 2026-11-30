// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';
import 'dart:typed_data';

import 'package:fluffychat/widgets/mxc_image.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:matrix/matrix.dart';

import '../utils/message_search/search_test_client.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Client client;
  late Room room;
  final cancelled = <String>[];
  late StreamSubscription<String> cancelListener;

  setUpAll(() async {
    client = await createSearchTestClient();
    room = client.rooms.firstWhere((room) => !room.isSpace);
  });

  setUp(() {
    cancelled.clear();
    cancelListener = client.onCancelSendEvent.stream.listen(cancelled.add);
  });
  tearDown(() => cancelListener.cancel());

  /// The message the chat shows the moment a photo or video is sent, before
  /// its file is cached or uploaded: sending, under the transaction ID.
  Event placeholder(String txid) => Event(
    content: {
      'msgtype': MessageTypes.Image,
      'body': 'PXL.jpg',
      'filename': 'PXL.jpg',
      'info': {'mimetype': 'image/jpeg', 'w': 40, 'h': 30},
    },
    type: EventTypes.Message,
    eventId: txid,
    senderId: client.userID!,
    originServerTs: DateTime(2026, 11, 29),
    room: room,
    status: EventStatus.sending,
    unsigned: {'transaction_id': txid},
  );

  Future<void> pump(WidgetTester tester, Event event) async {
    await tester.pumpWidget(
      MaterialApp(
        home: MxcImage(
          event: event,
          cacheKey: event.transactionId,
          cacheName: room.id,
          isThumbnail: false,
          width: 80,
          height: 60,
        ),
      ),
    );
    // The load starts after the first frame and talks to the database.
    for (var i = 0; i < 5; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)),
      );
      await tester.pump();
    }
  }

  testWidgets('a sending placeholder with no frame yet shows nothing and '
      'cancels nothing', (tester) async {
    await pump(tester, placeholder('txn-unsent-1'));
    expect(cancelled, isEmpty, reason: 'its own send must stay');
    expect(tester.takeException(), isNull);
    expect(find.byType(Image), findsNothing);
  });

  testWidgets('a sending placeholder shows the frame primed under its txid', (
    tester,
  ) async {
    final frame = Uint8List.fromList(List.filled(8, 0));
    MxcImage.prime(
      cacheName: room.id,
      cacheKey: 'txn-unsent-2',
      bytes: frame,
      pin: true,
    );
    addTearDown(() => MxcImage.unpin(room.id, 'txn-unsent-2'));
    await pump(tester, placeholder('txn-unsent-2'));
    expect(cancelled, isEmpty);
    expect(tester.takeException(), isNull);
  });
}
