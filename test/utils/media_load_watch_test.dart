// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:fluffychat/utils/media_load_watch.dart';
import 'package:fluffychat/widgets/matrix.dart';
import 'package:fluffychat/widgets/mxc_image.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:matrix/matrix.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../pages/chat_list/chat_list_fakes.dart';

/// Signed in, so pictures load.
class _Client extends FakeChatListClient {
  _Client(super.clientName, {required super.database});

  @override
  bool isLogged() => true;
}

/// A picture whose file comes from [download].
class _Picture extends Event {
  final Future<Uint8List> Function() download;

  _Picture(this.download, {required super.room})
    : super(
        type: EventTypes.Message,
        senderId: '@mia:x',
        eventId: '\$picture',
        originServerTs: DateTime(2026, 12),
        content: {
          'msgtype': MessageTypes.Image,
          'body': 'a.jpg',
          'url': 'mxc://x/a',
          'info': {'mimetype': 'image/jpeg'},
        },
      );

  @override
  Future<MatrixFile> downloadAndDecryptAttachment({
    bool getThumbnail = false,
    Future<Uint8List> Function(Uri)? downloadCallback,
    bool fromLocalStoreOnly = false,
    bool skipScanner = false,
    void Function(int)? onDownloadProgress,
  }) async => MatrixImageFile(
    bytes: await download(),
    name: 'a.jpg',
    mimeType: 'image/jpeg',
  );
}

/// The warnings the watch wrote since [from].
List<String> reports(int from) => [
  for (final event in Logs().outputEvents.skip(from))
    if (event.level == Level.warning && event.title.startsWith('Media loads'))
      event.title,
];

void main() {
  setUp(() {
    MediaLoadWatch.now = () => TestWidgetsFlutterBinding.instance.clock.now();
    // The test run turns the report's timer off (flutter_test_config.dart).
    MediaLoadWatch.makeTimer = Timer.new;
  });
  tearDown(MediaLoadWatch.reset);

  testWidgets('a load waiting over 10 s is reported with its step, and how '
      'many wait where', (tester) async {
    final from = Logs().outputEvents.length;
    final stuck = MediaLoadWatch.start('event \$a');
    unawaited(stuck.run('download', () => Completer<void>().future));
    final decoding = MediaLoadWatch.start('event \$b')..step = 'decode';
    final quick = MediaLoadWatch.start('event \$c');

    await tester.pump(const Duration(seconds: 5));
    quick.finish();
    expect(reports(from), isEmpty, reason: 'nothing has waited 10 s yet');

    await tester.pump(const Duration(seconds: 6));
    expect(reports(from), [
      'Media loads: 2 waiting, 2 for over 10 s. Oldest 10 s in "download" '
          '(event \$a). By step: "download" 1, "decode" 1.',
    ]);

    // Still stuck ten seconds later: reported again.
    await tester.pump(const Duration(seconds: 10));
    expect(reports(from), hasLength(2));
    expect(reports(from).last, contains('Oldest 20 s'));

    stuck.finish();
    decoding.finish();
    expect(MediaLoadWatch.openCount, 0);
    await tester.pump(const Duration(seconds: 30));
    expect(reports(from), hasLength(2), reason: 'nothing left to report');
  });

  testWidgets('the HTTP client and decryption name the step of the load '
      'they run for', (tester) async {
    final from = Logs().outputEvents.length;
    final body = StreamController<List<int>>();
    final client = MediaLoadHttpClient(
      MockClient.streaming(
        (request, _) async => http.StreamedResponse(body.stream, 200),
      ),
    );
    final watch = MediaLoadWatch.start('mxc://x/a');
    late http.StreamedResponse response;
    unawaited(
      watch.run('download', () async {
        response = await client.send(http.Request('GET', Uri.parse('x:/a')));
        await response.stream.toBytes();
        await MediaLoadWatch.during('decrypt', () => Completer<void>().future);
      }),
    );
    await tester.pump();
    expect(watch.step, MediaLoadHttpClient.receiving);
    await tester.pump(const Duration(seconds: 11));
    expect(
      reports(from).single,
      contains('in "${MediaLoadHttpClient.receiving}"'),
    );

    body
      ..add([1, 2, 3])
      ..close();
    await tester.pump();
    expect(watch.step, 'decrypt');
    await tester.pump(const Duration(seconds: 10));
    expect(reports(from).last, contains('in "decrypt" (mxc://x/a)'));

    // A request made for no load leaves the watch alone.
    await client.send(http.Request('GET', Uri.parse('x:/b')));
    expect(watch.step, 'decrypt');
    watch.finish();
  });

  group('MxcImage', () {
    late _Client client;
    late Room room;

    setUp(() async {
      client = await setUpFakeChatList<_Client>(
        'media load watch',
        create: (name, database) => _Client(name, database: database),
      );
      room = addFakeChat(client, '!mia:x', 'Mia', partner: '@mia:x');
    });

    tearDown(() => tearDownFakeChatList(client));

    Future<void> pumpPicture(WidgetTester tester, Event event) async {
      final prefs = await SharedPreferences.getInstance();
      await tester.pumpWidget(
        Provider<MatrixState>.value(
          value: FakeMatrix(client, prefs),
          child: MaterialApp(
            home: Center(
              child: MxcImage(event: event, isThumbnail: false, width: 200),
            ),
          ),
        ),
      );
    }

    testWidgets('a picture whose file never comes is reported as waiting '
        'in its download', (tester) async {
      final from = Logs().outputEvents.length;
      await pumpPicture(
        tester,
        _Picture(() => Completer<Uint8List>().future, room: room),
      );
      await tester.pump();
      expect(MediaLoadWatch.openCount, 1);
      await tester.pump(const Duration(seconds: 11));
      expect(reports(from).single, contains('in "download" (event \$picture)'));
      // Gone from the screen: no longer watched.
      await tester.pumpWidget(const SizedBox());
      expect(MediaLoadWatch.openCount, 0);
    });

    testWidgets('a picture that loads is watched until its first frame', (
      tester,
    ) async {
      final bytes = File(
        'test/fixtures/pending_media/onigiri.jpg',
      ).readAsBytesSync();
      final from = Logs().outputEvents.length;
      await pumpPicture(tester, _Picture(() async => bytes, room: room));
      await tester.pump();
      for (var i = 0; i < 20 && MediaLoadWatch.openCount > 0; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 50)),
        );
        await tester.pump();
      }
      expect(find.byType(RawImage), findsOneWidget);
      expect(MediaLoadWatch.openCount, 0, reason: 'its first frame ended it');
      await tester.pump(const Duration(seconds: 11));
      expect(reports(from), isEmpty);
    });

    testWidgets('a picture gone while it waits to retry starts no new load', (
      tester,
    ) async {
      var tries = 0;
      await pumpPicture(
        tester,
        _Picture(() async {
          tries++;
          throw const SocketException('offline');
        }, room: room),
      );
      await tester.pump();
      expect(tries, 1);
      expect(MediaLoadWatch.openCount, 1, reason: 'waiting to retry');
      await tester.pumpWidget(const SizedBox());
      expect(MediaLoadWatch.openCount, 0);
      // Past the 2 s retry wait.
      await tester.pump(const Duration(seconds: 3));
      expect(tries, 1, reason: 'no try after the picture left the screen');
      expect(MediaLoadWatch.openCount, 0);
    });
  });
}
