// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:convert';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:fluffychat/config/setting_keys.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pages/media_browser/media_tiles.dart';
import 'package:fluffychat/utils/media_browser/fake_media_browser_source.dart';
import 'package:fluffychat/utils/media_browser/media_browser_source.dart';
import 'package:fluffychat/utils/media_browser/media_classifier.dart';
import 'package:fluffychat/widgets/matrix.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:matrix/matrix.dart' hide MediaKind;
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../utils/message_search/search_test_client.dart';
import '../../widgets/link_preview_fakes.dart';

class _FakeMatrix extends MatrixState {
  final Client fakeClient;

  _FakeMatrix(this.fakeClient);

  @override
  Client get client => fakeClient;
}

void main() {
  late Client client;
  late Room room;
  final server = LinkPreviewServer();
  const link = 'https://metrp.io/i/IpoOe4';

  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    await AppSettings.init(loadWebConfigFile: false);
    client = await createSearchTestClient(httpClient: server);
    room = client.rooms.firstWhere((room) => !room.isSpace);
    await client.authenticatedMediaSupported();
  });

  setUp(server.reset);

  /// The Links entry the media browser makes of a bridged message whose
  /// preview has [picture].
  MediaItem linkItem(Map<String, Object?> picture) => classifyMediaEvent(
    RawMediaEvent(
      eventId: r'$link',
      senderId: '@metropolis:example.org',
      timestamp: DateTime(2026, 12, 1, 9, 39).millisecondsSinceEpoch,
      content: {
        'msgtype': 'm.text',
        'body': 'View your visit details at $link',
        'com.beeper.linkpreviews': [
          {'matched_url': link, 'og:title': 'Metropolis', ...picture},
        ],
      },
    ),
    roomId: room.id,
  ).single;

  Map<String, Object?> favicon(String mediaId) => {
    'og:image': 'mxc://fakeserver.notexisting/$mediaId',
    'og:image:type': 'image/vnd.microsoft.icon',
    'matrix:image:size': 1150,
  };

  Map<String, Object?> picture(String mediaId) => {
    'og:image': 'mxc://fakeserver.notexisting/$mediaId',
    'og:image:type': 'image/png',
    'og:image:width': 1200,
    'og:image:height': 630,
  };

  Future<void> pumpCard(WidgetTester tester, MediaItem item) async {
    final source = FakeMediaBrowserSource(const {});
    addTearDown(source.dispose);
    await tester.pumpWidget(
      Provider<MatrixState>.value(
        value: _FakeMatrix(client),
        child: MaterialApp(
          localizationsDelegates: L10n.localizationsDelegates,
          supportedLocales: L10n.supportedLocales,
          home: Scaffold(
            body: Center(
              child: SizedBox(
                width: 380,
                height: MediaLinkCard.height,
                child: MediaLinkCard(
                  item: item,
                  scope: MediaTileScope(client, source),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    // The download and the decoding are real async work the test clock
    // does not run.
    for (var round = 0; round < 8; round++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)),
      );
      await tester.pumpAndSettle();
    }
  }

  Finder inCard(Finder finder) =>
      find.descendant(of: find.byType(MediaLinkCard), matching: finder);

  /// The link glyph on a tonal circle a link without a picture shows.
  Finder glyph() => inCard(find.byType(CircleAvatar));

  ui.Image? drawnImage(WidgetTester tester) {
    final raw = inCard(find.byType(RawImage));
    if (raw.evaluate().isEmpty) return null;
    return tester.widget<RawImage>(raw).image;
  }

  testWidgets('an ICO preview shows the site icon, from its original', (
    tester,
  ) async {
    server.files['favicon'] = faviconIco();
    await pumpCard(tester, linkItem(favicon('favicon')));
    final icon = inCard(find.byType(Image));
    expect(icon, findsOneWidget);
    final size = tester.getSize(icon);
    expect(size.width, inInclusiveRange(32, 40));
    expect(size.height, size.width);
    expect(server.mediaRequests, ['download favicon']);
    expect(drawnImage(tester), isNotNull);
    // The glyph it showed while loading stays behind the icon, hidden.
    expect(glyph().hitTestable(), findsNothing);
  });

  testWidgets('an ICO that cannot load shows the link glyph', (tester) async {
    await pumpCard(tester, linkItem(favicon('missing-favicon')));
    expect(glyph(), findsOneWidget);
    expect(inCard(find.byType(Image)), findsNothing);
    expect(server.mediaRequests, ['download missing-favicon']);
  });

  testWidgets('a picture of the page keeps its thumbnail', (tester) async {
    server.thumbnails['page'] = onePixelPng;
    await pumpCard(tester, linkItem(picture('page')));
    final image = inCard(find.byType(Image));
    expect(image, findsOneWidget);
    expect(tester.getSize(image), const Size.square(80));
    expect(server.mediaRequests, ['thumbnail page']);
    expect(drawnImage(tester), isNotNull);
  });

  testWidgets('a picture without a thumbnail shows the link glyph', (
    tester,
  ) async {
    // A list row never loads more than a thumbnail of a page's picture.
    server.files['no-thumbnail'] = onePixelPng;
    await pumpCard(tester, linkItem(picture('no-thumbnail')));
    expect(glyph(), findsOneWidget);
    expect(inCard(find.byType(Image)), findsNothing);
    expect(server.mediaRequests, ['thumbnail no-thumbnail']);
  });

  testWidgets('a thumbnail that does not decode shows the link glyph', (
    tester,
  ) async {
    server.thumbnails['garbage'] = Uint8List.fromList(
      utf8.encode('<html></html>'),
    );
    await pumpCard(tester, linkItem(picture('garbage')));
    expect(glyph(), findsOneWidget);
    expect(inCard(find.byIcon(Icons.broken_image_outlined)), findsNothing);
  });
}
