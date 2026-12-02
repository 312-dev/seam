// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:fluffychat/config/setting_keys.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pages/media_browser/media_tiles.dart';
import 'package:fluffychat/utils/media_browser/fake_media_browser_source.dart';
import 'package:fluffychat/utils/media_browser/media_classifier.dart';
import 'package:fluffychat/widgets/matrix.dart';
import 'package:fluffychat/widgets/mxc_image.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:material_ui/material_ui.dart';
import 'package:matrix/matrix.dart' hide MediaKind;
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../utils/message_search/search_test_client.dart';
import 'link_preview_fakes.dart';

class _FakeMatrix extends MatrixState {
  final Client fakeClient;

  _FakeMatrix(this.fakeClient);

  @override
  Client get client => fakeClient;
}

const _server = 'fakeserver.notexisting';

/// A picture the server no longer has says so, quietly, where it would
/// have been; one it only cannot make a thumbnail of shows from its file;
/// a failure that can pass is still tried again.
void main() {
  late Client client;
  late Room room;
  final server = LinkPreviewServer();

  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    await AppSettings.init(loadWebConfigFile: false);
    client = await createSearchTestClient(httpClient: server);
    room = client.rooms.firstWhere((room) => !room.isSpace);
    await client.authenticatedMediaSupported();
  });

  setUp(() {
    server.reset();
    MxcImage.clearCache(mediaThumbnailCacheName);
  });

  final bmp = img.encodeBmp(
    img.Image(width: 40, height: 40)..clear(img.ColorRgb8(60, 140, 200)),
  );
  final png = img.encodePng(
    img.Image(width: 40, height: 40)..clear(img.ColorRgb8(200, 140, 60)),
  );

  Future<void> pump(WidgetTester tester, Widget child) async {
    await tester.pumpWidget(
      Provider<MatrixState>.value(
        value: _FakeMatrix(client),
        child: MaterialApp(
          localizationsDelegates: L10n.localizationsDelegates,
          supportedLocales: L10n.supportedLocales,
          home: Scaffold(body: Center(child: child)),
        ),
      ),
    );
    // The download and the decoding are real async work the test clock
    // does not run.
    for (var round = 0; round < 8; round++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)),
      );
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  Widget tile(String id, {String mimetype = 'image/png'}) {
    final source = FakeMediaBrowserSource(const {});
    addTearDown(source.dispose);
    final item = classifyMediaEvent(
      RawMediaEvent(
        eventId: '\$$id',
        senderId: '@drew:example.org',
        timestamp: DateTime(2026, 12, 1).millisecondsSinceEpoch,
        content: {
          'msgtype': 'm.image',
          'body': id,
          'url': 'mxc://$_server/$id',
          'info': {'mimetype': mimetype, 'w': 40, 'h': 40},
        },
      ),
      roomId: room.id,
    ).single;
    return SizedBox.square(
      dimension: 96,
      child: MediaThumbTile(
        item: item,
        extent: 96,
        scope: MediaTileScope(client, source),
      ),
    );
  }

  final gone = find.text('No longer available');
  final tryAgain = find.byIcon(Icons.refresh_rounded);
  final picture = find.byType(RawImage);

  bool drawn(WidgetTester tester) =>
      picture.evaluate().isNotEmpty &&
      tester.widget<RawImage>(picture).image != null;

  testWidgets('a tile of a picture the server no longer has says so, after '
      'asking for the file itself', (tester) async {
    await pump(tester, tile('gone'));
    expect(gone, findsOneWidget);
    expect(tryAgain, findsNothing);
    expect(server.mediaRequests, ['thumbnail gone', 'download gone']);
  });

  testWidgets('a picture the server cannot make a thumbnail of shows from '
      'its file', (tester) async {
    server.files['bmp'] = bmp;
    await pump(tester, tile('bmp', mimetype: 'image/bmp'));
    expect(drawn(tester), isTrue);
    expect(gone, findsNothing);
    expect(tryAgain, findsNothing);
    expect(server.mediaRequests, ['thumbnail bmp', 'download bmp']);
  });

  testWidgets('a picture in a bubble that is gone says so', (tester) async {
    await pump(
      tester,
      MxcImage(
        uri: Uri.parse('mxc://$_server/gone'),
        width: 190,
        height: 150,
        isThumbnail: false,
        client: client,
        placeholder: (_) => const SizedBox(width: 190, height: 150),
      ),
    );
    expect(gone, findsOneWidget);
    expect(tryAgain, findsNothing);
  });

  testWidgets('an image message whose thumbnail is gone shows its file', (
    tester,
  ) async {
    server.files['full'] = png;
    final event = Event(
      content: {
        'msgtype': MessageTypes.Image,
        'body': 'full.png',
        'url': 'mxc://$_server/full',
        'info': {
          'mimetype': 'image/png',
          'thumbnail_url': 'mxc://$_server/gone-thumb',
          'thumbnail_info': {'mimetype': 'image/png'},
        },
      },
      type: EventTypes.Message,
      eventId: r'$full',
      senderId: '@drew:example.org',
      originServerTs: DateTime(2026, 12, 1),
      room: room,
    );
    await pump(
      tester,
      MxcImage(event: event, width: 190, height: 150, client: client),
    );
    expect(drawn(tester), isTrue);
    expect(gone, findsNothing);
  });

  testWidgets('an avatar whose picture is gone keeps its placeholder, with '
      'no button to try again', (tester) async {
    await pump(
      tester,
      MxcImage(
        uri: Uri.parse('mxc://$_server/gone'),
        width: 40,
        height: 40,
        client: client,
        placeholder: (_) => const Text('GA'),
      ),
    );
    expect(find.text('GA'), findsOneWidget);
    expect(gone, findsNothing);
    expect(tryAgain, findsNothing);
  });

  testWidgets('a busy server is asked again, and then offers to try again', (
    tester,
  ) async {
    server.failures['busy'] = 500;
    await pump(
      tester,
      MxcImage(
        uri: Uri.parse('mxc://$_server/busy'),
        width: 190,
        height: 150,
        isThumbnail: false,
        client: client,
        placeholder: (_) => const SizedBox(width: 190, height: 150),
      ),
    );
    // Tried again after 2, 4, 8 and 16 seconds.
    for (var round = 0; round < 6; round++) {
      await tester.pump(const Duration(seconds: 17));
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)),
      );
    }
    await tester.pump();
    expect(server.mediaRequests.length, 5);
    expect(tryAgain, findsOneWidget);
    expect(gone, findsNothing);
  });
}
