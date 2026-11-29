// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

// ignore_for_file: depend_on_referenced_packages, avoid_print

// Counts what the media browser builds over 2,000 images: on first show,
// per frame of a scroll, and when another kind or the next page loads.

import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pages/media_browser/media_browser_page.dart';
import 'package:fluffychat/pages/media_browser/media_tiles.dart';
import 'package:fluffychat/utils/media_browser/fake_media_browser_source.dart';
import 'package:fluffychat/utils/media_browser/media_browser_source.dart';
import 'package:fluffychat/widgets/matrix.dart';
import 'package:flutter/widgets.dart' as widgets;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../pages/chat_list/chat_list_fakes.dart';
import '../pages/media_browser/media_browser_test.dart' show fakeItems;

/// How many media tiles were built while [body] ran.
Future<int> countTiles(Future<void> Function() body) async {
  var tiles = 0;
  final previous = widgets.debugOnRebuildDirtyWidget;
  widgets.debugOnRebuildDirtyWidget = (element, _) {
    if (element.widget is MediaThumbTile) tiles++;
  };
  try {
    await body();
  } finally {
    widgets.debugOnRebuildDirtyWidget = previous;
  }
  return tiles;
}

void main() {
  late FakeChatListClient client;

  setUp(() async {
    client = await setUpFakeChatList('media browser perf');
    addFakeChat(client, '!room:x', 'Avery Stone', partner: '@a:x');
  });

  tearDown(() => tearDownFakeChatList(client));

  testWidgets('2,000 images: builds stay proportional to the screen', (
    tester,
  ) async {
    final source = FakeMediaBrowserSource({
      MediaKind.image: fakeItems(MediaKind.image, 2000),
      MediaKind.link: fakeItems(MediaKind.link, 200),
    });
    addTearDown(source.dispose);
    await source.loadMore(MediaKind.image, pageSize: 1000);
    await source.loadMore(MediaKind.link, pageSize: 60);
    final prefs = await SharedPreferences.getInstance();
    tester.view.physicalSize = const Size(412, 915);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    final first = await countTiles(() async {
      await tester.pumpWidget(
        Provider<MatrixState>.value(
          value: FakeMatrix(client, prefs),
          child: MaterialApp(
            localizationsDelegates: L10n.localizationsDelegates,
            supportedLocales: L10n.supportedLocales,
            home: MediaBrowserPage(
              roomId: '!room:x',
              source: source,
              initialKind: MediaKind.image,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
    });

    // One screen's scroll, in frames of 16 ms.
    final scrollable = find.byType(CustomScrollView).first;
    final gesture = await tester.startGesture(tester.getCenter(scrollable));
    var frames = 0;
    final scroll = await countTiles(() async {
      for (var i = 0; i < 30; i++) {
        await gesture.moveBy(const Offset(0, -30));
        await tester.pump(const Duration(milliseconds: 16));
        frames++;
      }
    });
    await gesture.up();
    await tester.pumpAndSettle();

    // Another kind's page arriving does not touch the image grid.
    final otherKind = await countTiles(() async {
      await source.loadMore(MediaKind.link);
      await tester.pump();
    });

    // The next page of images rebuilds the tiles alive, not the 1,000+.
    final nextPage = await countTiles(() async {
      await source.loadMore(MediaKind.image);
      await tester.pump();
    });

    print(
      'media browser, 2000 images: first show built $first tiles, '
      '${(scroll / frames).toStringAsFixed(1)} per scroll frame '
      '($scroll over $frames), link page $otherKind, image page $nextPage',
    );
    expect(first, lessThan(120));
    expect(scroll / frames, lessThan(8));
    expect(otherKind, 0);
    expect(nextPage, lessThan(120));
  });
}
