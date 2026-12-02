// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

// Renders media the server no longer has, as built, in real media grid
// tiles at a phone's four-column width and in a bubble, light and dark:
// loaded pictures, a file that is gone, a BMP the server has no thumbnail
// of (drawn from its file) and an MP4 with no thumbnail and no still (its
// placeholder and play glyph). To build/missing_media/<theme>.png and
// sheet.png:
//
//   flutter test test/mockups/missing_media_test.dart

import 'dart:io';
import 'dart:ui' as ui;

import 'package:fluffychat/config/setting_keys.dart';
import 'package:fluffychat/config/themes.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pages/media_browser/media_tiles.dart';
import 'package:fluffychat/utils/media_browser/fake_media_browser_source.dart';
import 'package:fluffychat/utils/media_browser/media_browser_source.dart';
import 'package:fluffychat/utils/media_browser/media_classifier.dart';
import 'package:fluffychat/widgets/matrix.dart';
import 'package:fluffychat/widgets/mxc_image.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:material_ui/material_ui.dart';
import 'package:matrix/matrix.dart' hide MediaKind;
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../utils/message_search/search_test_client.dart';
import '../widgets/link_preview_fakes.dart';

class _FakeMatrix extends MatrixState {
  final Client fakeClient;

  _FakeMatrix(this.fakeClient);

  @override
  Client get client => fakeClient;
}

const _extent = 96.0;
const _server = 'fakeserver.notexisting';

/// A photo-like picture, warm or cool.
img.Image _photo({bool cool = false}) {
  final image = img.Image(width: 300, height: 300);
  for (var y = 0; y < image.height; y++) {
    for (var x = 0; x < image.width; x++) {
      final t = (x + y) / (image.width + image.height);
      image.setPixelRgb(
        x,
        y,
        cool ? (60 + 80 * t).round() : (220 - 90 * t).round(),
        cool ? (140 - 40 * t).round() : (150 - 80 * t).round(),
        cool ? (200 - 60 * t).round() : (90 - 50 * t).round(),
      );
    }
  }
  return image;
}

void main() {
  late Client client;
  late Room room;
  final server = LinkPreviewServer();
  final out = Directory('build/missing_media');

  setUpAll(() async {
    final loader = FontLoader('GoogleSansFlex');
    for (final weight in ['Regular', 'Medium', 'SemiBold', 'Bold']) {
      final file = File(
        'assets/fonts/google_sans_flex/GoogleSansFlex-$weight.ttf',
      );
      loader.addFont(
        Future.value(ByteData.sublistView(file.readAsBytesSync())),
      );
    }
    await loader.load();
    final icons = File(
      '${File(Platform.resolvedExecutable).parent.parent.parent.path}'
      '/material_fonts/MaterialIcons-Regular.otf',
    );
    final iconLoader = FontLoader('MaterialIcons')
      ..addFont(Future.value(ByteData.sublistView(icons.readAsBytesSync())));
    await iconLoader.load();
    SharedPreferences.setMockInitialValues({});
    await AppSettings.init(loadWebConfigFile: false);
    client = await createSearchTestClient(httpClient: server);
    room = client.rooms.firstWhere((room) => !room.isSpace);
    await client.authenticatedMediaSupported();
    out.createSync(recursive: true);
  });

  setUp(() {
    server.reset();
    final warm = img.encodePng(_photo());
    final cool = img.encodePng(_photo(cool: true));
    server.files['warm'] = warm;
    server.thumbnails['warm'] = warm;
    server.files['cool'] = cool;
    server.thumbnails['cool'] = cool;
    // A BMP the server keeps but has no thumbnail of.
    server.files['bmp'] = img.encodeBmp(_photo(cool: true));
    server.files['mp4'] = Uint8List(64);
  });

  MediaItem item(String id, String msgtype, String mimetype) =>
      classifyMediaEvent(
        RawMediaEvent(
          eventId: '\$$id',
          senderId: '@drew:example.org',
          timestamp: DateTime(2026, 12, 1).millisecondsSinceEpoch,
          content: {
            'msgtype': msgtype,
            'body': id,
            'url': 'mxc://$_server/$id',
            'info': {'mimetype': mimetype, 'w': 300, 'h': 300},
          },
        ),
        roomId: room.id,
      ).single;

  for (final brightness in Brightness.values) {
    testWidgets(brightness.name, (tester) async {
      tester.view.physicalSize = const Size(412 * 2, 760 * 2);
      tester.view.devicePixelRatio = 2;
      addTearDown(tester.view.reset);
      final source = FakeMediaBrowserSource(const {});
      addTearDown(source.dispose);
      final scope = MediaTileScope(client, source);
      Widget tile(MediaItem item) =>
          MediaThumbTile(item: item, extent: _extent, scope: scope);
      Widget row(String label, List<Widget> tiles) => Padding(
        padding: const EdgeInsets.fromLTRB(4, 8, 4, 0),
        child: Builder(
          builder: (context) => Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: 4,
            children: [
              Text(label, style: Theme.of(context).textTheme.labelMedium),
              Row(
                spacing: 4,
                children: [
                  for (final t in tiles)
                    SizedBox.square(dimension: _extent, child: t),
                ],
              ),
            ],
          ),
        ),
      );
      await tester.pumpWidget(
        RepaintBoundary(
          key: const ValueKey('shot'),
          child: Provider<MatrixState>.value(
            value: _FakeMatrix(client),
            child: MaterialApp(
              debugShowCheckedModeBanner: false,
              localizationsDelegates: L10n.localizationsDelegates,
              supportedLocales: L10n.supportedLocales,
              builder: (context, child) => Theme(
                data: FluffyThemes.buildTheme(context, brightness),
                child: child!,
              ),
              home: Scaffold(
                body: ListView(
                  children: [
                    row('Loaded', [
                      tile(item('warm', 'm.image', 'image/png')),
                      tile(item('cool', 'm.image', 'image/png')),
                    ]),
                    row('Gone from the server', [
                      tile(item('gone', 'm.image', 'image/png')),
                    ]),
                    row('BMP the server has no thumbnail of, from its file', [
                      tile(item('bmp', 'm.image', 'image/bmp')),
                    ]),
                    row('MP4 with no thumbnail and no still', [
                      tile(item('mp4', 'm.video', 'video/mp4')),
                    ]),
                    Padding(
                      padding: const EdgeInsets.fromLTRB(4, 12, 4, 0),
                      child: Builder(
                        builder: (context) => Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          spacing: 4,
                          children: [
                            Text(
                              'Gone, in a bubble',
                              style: Theme.of(context).textTheme.labelMedium,
                            ),
                            Row(
                              spacing: 8,
                              children: [
                                ClipRRect(
                                  borderRadius: BorderRadius.circular(16),
                                  child: MxcImage(
                                    uri: Uri.parse('mxc://$_server/gone'),
                                    width: 190,
                                    height: 150,
                                    fit: BoxFit.cover,
                                    isThumbnail: false,
                                    client: client,
                                    placeholder: (context) => ColoredBox(
                                      color: Theme.of(
                                        context,
                                      ).colorScheme.surfaceContainerHighest,
                                      child: const SizedBox(
                                        width: 190,
                                        height: 150,
                                      ),
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      );
      for (var round = 0; round < 8; round++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 50)),
        );
        await tester.pump(const Duration(milliseconds: 200));
      }
      final boundary = tester.renderObject<RenderRepaintBoundary>(
        find.byKey(const ValueKey('shot')),
      );
      await tester.runAsync(() async {
        final image = await boundary.toImage(pixelRatio: 2);
        final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
        image.dispose();
        File(
          '${out.path}/${brightness.name}.png',
        ).writeAsBytesSync(bytes!.buffer.asUint8List());
      });
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 1));
    });
  }

  test('sheet', () {
    const gap = 24;
    final panels = [
      for (final theme in ['light', 'dark'])
        img.decodePng(File('${out.path}/$theme.png').readAsBytesSync())!,
    ];
    final sheet = img.Image(
      width: panels.fold(gap, (w, p) => w + p.width + gap),
      height: panels.first.height + 2 * gap,
    );
    img.fill(sheet, color: img.ColorRgb8(18, 18, 20));
    var x = gap;
    for (final panel in panels) {
      img.compositeImage(sheet, panel, dstX: x, dstY: gap);
      x += panel.width + gap;
    }
    File('${out.path}/sheet.png').writeAsBytesSync(img.encodePng(sheet));
  });
}
