// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

// ignore_for_file: depend_on_referenced_packages

import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pages/media_browser/media_browser_page.dart';
import 'package:fluffychat/pages/media_browser/media_channels.dart';
import 'package:fluffychat/pages/media_browser/media_tiles.dart';
import 'package:fluffychat/utils/media_browser/fake_media_browser_source.dart';
import 'package:fluffychat/utils/media_browser/media_browser_source.dart';
import 'package:fluffychat/widgets/matrix.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:matrix/matrix.dart' hide MediaKind;
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../chat_list/chat_list_fakes.dart';

/// [count] items of [kind] in [roomId], newest first.
List<MediaItem> fakeItems(
  MediaKind kind,
  int count, {
  String roomId = '!room:x',
}) => [
  for (var i = 0; i < count; i++)
    MediaItem(
      eventId: '\$${kind.name}$i',
      roomId: roomId,
      kind: kind,
      sentAt: DateTime(2026, 11, 1).subtract(Duration(hours: i)),
      senderId: '@someone:x',
      mxc: Uri.parse('mxc://x/${kind.name}$i'),
      duration: kind == MediaKind.video ? Duration(seconds: 5 + i) : null,
      url: kind == MediaKind.link
          ? Uri.parse('https://example.com/page$i')
          : null,
      title: kind == MediaKind.link ? 'Page $i' : null,
      fileName: kind == MediaKind.file ? 'file$i.pdf' : null,
      sizeBytes: kind == MediaKind.file ? 1000 * (i + 1) : null,
    ),
];

/// A source over [items] with [loaded] items of each kind already loaded,
/// as a source looks once its first pages are in.
Future<FakeMediaBrowserSource> fakeSource(
  List<MediaItem> items, {
  int loaded = 60,
}) async {
  final source = FakeMediaBrowserSource({
    for (final kind in MediaKind.values)
      kind: [
        for (final item in items)
          if (item.kind == kind) item,
      ],
  });
  for (final kind in MediaKind.values) {
    await source.loadMore(kind, pageSize: loaded);
  }
  source.loadMoreCalls.clear();
  return source;
}

void main() {
  late FakeChatListClient client;
  late Room room;

  setUp(() async {
    client = await setUpFakeChatList('media browser test');
    room = addFakeChat(client, '!room:x', 'Avery Stone', partner: '@a:x');
  });

  tearDown(() => tearDownFakeChatList(client));

  Future<void> pumpBrowser(
    WidgetTester tester,
    MediaBrowserSource source, {
    MediaKind? kind,
  }) async {
    final prefs = await SharedPreferences.getInstance();
    tester.view.physicalSize = const Size(412, 915);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      Provider<MatrixState>.value(
        value: FakeMatrix(client, prefs),
        child: MaterialApp(
          localizationsDelegates: L10n.localizationsDelegates,
          supportedLocales: L10n.supportedLocales,
          home: MediaBrowserPage(
            roomId: room.id,
            source: source,
            initialKind: kind,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('a grid of 2,000 images builds only the tiles near the screen', (
    tester,
  ) async {
    final source = await fakeSource(
      fakeItems(MediaKind.image, 2000),
      loaded: 2000,
    );
    addTearDown(source.dispose);
    await pumpBrowser(tester, source, kind: MediaKind.image);

    final built = find.byType(MediaThumbTile).evaluate().length;
    // Four columns of 94 px on a 915 px screen, plus a screen's worth of
    // cache: a few dozen, not thousands.
    expect(built, greaterThan(20));
    expect(built, lessThan(120));

    await tester.drag(
      find.byType(CustomScrollView).first,
      const Offset(0, -20000),
    );
    await tester.pump();
    expect(find.byType(MediaThumbTile).evaluate().length, lessThan(120));
  });

  testWidgets('scrolling to the end of what is loaded loads the next page', (
    tester,
  ) async {
    final source = await fakeSource(
      fakeItems(MediaKind.image, 1000),
      loaded: 240,
    );
    addTearDown(source.dispose);
    await pumpBrowser(tester, source, kind: MediaKind.image);
    // 240 images are 60 rows, far past the screen and its cache.
    expect(source.loadMoreCalls[MediaKind.image], isNull);

    await tester.drag(
      find.byType(CustomScrollView).first,
      const Offset(0, -5000),
    );
    await tester.pumpAndSettle();
    // The end is near, so the next pages load, but not all thousand.
    expect(source.loadMoreCalls[MediaKind.image], greaterThanOrEqualTo(1));
    final loaded = source.items(MediaKind.image).value.length;
    expect(loaded, greaterThan(240));
    expect(loaded, lessThan(1000));
  });

  testWidgets('a new page rebuilds its own section only', (tester) async {
    final source = await fakeSource([
      ...fakeItems(MediaKind.image, 4),
      ...fakeItems(MediaKind.link, 2),
    ], loaded: 2);
    addTearDown(source.dispose);
    await pumpBrowser(tester, source);
    final linkCard = find.byType(MediaLinkCard).first;
    final before = tester.widget(linkCard);
    await source.loadMore(MediaKind.image);
    await tester.pump();
    expect(find.byType(MediaThumbTile), findsNWidgets(4));
    // The links section was not rebuilt: its card is the same widget.
    expect(identical(tester.widget(linkCard), before), isTrue);
  });

  testWidgets('the overview shows two rows per kind, See all shows all', (
    tester,
  ) async {
    final source = await fakeSource([
      ...fakeItems(MediaKind.image, 30),
      ...fakeItems(MediaKind.link, 5),
    ]);
    addTearDown(source.dispose);
    await pumpBrowser(tester, source);
    expect(find.byType(MediaThumbTile), findsNWidgets(8));
    expect(find.text('Images'), findsWidgets);
    expect(find.text('Links'), findsWidgets);
    // No chip for a kind without items.
    expect(find.widgetWithText(FilterChip, 'Places'), findsNothing);

    await tester.tap(find.text('See all').first);
    await tester.pump();
    expect(find.byType(MediaThumbTile).evaluate().length, greaterThan(8));
    expect(find.byType(MediaLinkCard), findsNothing);

    // Back goes to the overview, not out of the page.
    final navigator = tester.state<NavigatorState>(find.byType(Navigator));
    await navigator.maybePop();
    await tester.pump();
    expect(find.byType(MediaLinkCard), findsWidgets);
  });

  testWidgets('searching narrows the items and says when nothing matches', (
    tester,
  ) async {
    final source = await fakeSource(fakeItems(MediaKind.link, 5));
    addTearDown(source.dispose);
    await pumpBrowser(tester, source);
    await tester.enterText(find.byType(TextField), 'Page 3');
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.byType(MediaLinkCard), findsOneWidget);
    await tester.enterText(find.byType(TextField), 'nothing like it');
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('Nothing matches your search'), findsOneWidget);
  });

  testWidgets('an item of a linked chat carries its channel badge', (
    tester,
  ) async {
    final prefs = await SharedPreferences.getInstance();
    final source = await fakeSource(const []);
    addTearDown(source.dispose);
    final scope = MediaTileScope(
      client,
      source,
      channels: const MediaChannels({
        '!room:x': MediaChannel(
          roomId: '!room:x',
          name: 'iMessage',
          color: Color(0xFF34C759),
        ),
      }),
    );
    await tester.pumpWidget(
      Provider<MatrixState>.value(
        value: FakeMatrix(client, prefs),
        child: MaterialApp(
          localizationsDelegates: L10n.localizationsDelegates,
          supportedLocales: L10n.supportedLocales,
          home: SizedBox.square(
            dimension: 100,
            child: MediaThumbTile(
              item: fakeItems(MediaKind.video, 1).single,
              extent: 100,
              scope: scope,
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byType(MediaChannelBadge), findsOneWidget);
    expect(find.text('0:05'), findsOneWidget);
  });
}
