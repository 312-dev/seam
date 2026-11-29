// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

// ignore_for_file: depend_on_referenced_packages

// Renders the chat details and the media browser at phone size in the dark
// theme, with fake people and generated placeholder pictures, to PNG files
// under build/media_browser_shots:
//
//   flutter test test/screenshots/media_browser_test.dart

import 'dart:io';
import 'dart:math';
import 'dart:ui' as ui;

import 'package:fluffychat/config/themes.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pages/chat_details/chat_details.dart';
import 'package:fluffychat/pages/media_browser/media_browser_page.dart';
import 'package:fluffychat/utils/media_browser/fake_media_browser_source.dart';
import 'package:fluffychat/utils/media_browser/media_browser_source.dart';
import 'package:fluffychat/utils/merged_contacts/store.dart';
import 'package:fluffychat/widgets/matrix.dart';
import 'package:fluffychat/widgets/mxc_image.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:matrix/matrix.dart' hide MediaKind;
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../pages/chat_list/chat_list_fakes.dart';

final _out = Directory('build/media_browser_shots');

const _people = {
  '@imessage_tel=3a+15550100001:x': 'Avery Stone',
  '@imessage_tel=3a+15550100002:x': 'Jordan Lee',
  '@imessage_tel=3a+15550100003:x': 'Sam Rivera',
  '@imessage_tel=3a+15550100004:x': 'Priya Nair',
  '@imessage_tel=3a+15550100005:x': 'Theo Park',
};

/// A generic landscape: a sky in [hue], a sun and two hills.
Future<Uint8List> _picture(int seed) async {
  const size = 256.0;
  final random = Random(seed);
  final hue = random.nextDouble() * 360;
  final recorder = ui.PictureRecorder();
  final canvas = Canvas(recorder);
  final sky = HSLColor.fromAHSL(1, hue, 0.55, 0.62).toColor();
  final low = HSLColor.fromAHSL(1, (hue + 40) % 360, 0.5, 0.78).toColor();
  canvas.drawRect(
    const Rect.fromLTWH(0, 0, size, size),
    Paint()
      ..shader = ui.Gradient.linear(Offset.zero, const Offset(0, size), [
        sky,
        low,
      ]),
  );
  canvas.drawCircle(
    Offset(40 + random.nextDouble() * 176, 70),
    26,
    Paint()..color = const Color(0xFFFFF3C4),
  );
  for (var i = 0; i < 2; i++) {
    final hill = HSLColor.fromAHSL(
      1,
      (hue + 150 + i * 20) % 360,
      0.35,
      0.32 + i * 0.1,
    ).toColor();
    final path = Path()..moveTo(0, size);
    final top = 140 + i * 40 + random.nextDouble() * 30;
    path.quadraticBezierTo(
      random.nextDouble() * size,
      top - 60,
      size,
      top + random.nextDouble() * 20,
    );
    path.lineTo(size, size);
    canvas.drawPath(path, Paint()..color = hill);
  }
  final image = await recorder.endRecording().toImage(256, 256);
  final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
  image.dispose();
  return bytes!.buffer.asUint8List();
}

List<MediaItem> _items(
  List<String> roomIds, {
  int images = 140,
  int videos = 18,
  int links = 6,
  int files = 4,
}) {
  final senders = _people.keys.toList();
  final now = DateTime(2026, 11, 28, 19, 40);
  MediaItem item(
    MediaKind kind,
    int i, {
    Map<String, Object?> extra = const {},
  }) {
    final roomId = roomIds[i % roomIds.length];
    return MediaItem(
      eventId: '\$${kind.name}$i',
      roomId: roomId,
      kind: kind,
      sentAt: now.subtract(Duration(hours: 7 * i + kind.index)),
      senderId: senders[i % senders.length],
      mxc: Uri.parse('mxc://x/${kind.name}$i'),
      thumbnailMxc: kind == MediaKind.video
          ? Uri.parse('mxc://x/${kind.name}${i}thumb')
          : null,
      duration: kind == MediaKind.video ? Duration(seconds: 6 + i * 3) : null,
      url: switch (extra['url']) {
        final String url => Uri.parse(url),
        _ => null,
      },
      title: extra['title'] as String?,
      fileName: extra['fileName'] as String?,
      sizeBytes: extra['sizeBytes'] as int?,
      mimeType: extra['mimeType'] as String?,
    );
  }

  const linkPages = [
    ('Trail map and parking', 'https://parks.example.org/trails/ridge-loop'),
    ('Cabin listing, 3 bedrooms', 'https://stays.example.com/listing/48213'),
    ('https://bloom.example.net', 'https://bloom.example.net'),
    ('Weekend forecast', 'https://weather.example.com/forecast'),
    ('Recipe: smoky lentil soup', 'https://cook.example.com/lentil-soup'),
    ('Concert tickets', 'https://tickets.example.com/e/9921'),
  ];
  const fileNames = [
    ('itinerary.pdf', 'application/pdf', 248000),
    ('packing-list.txt', 'text/plain', 2100),
    ('photos-day-1.zip', 'application/zip', 48200000),
    ('budget.xlsx', 'application/vnd.ms-excel', 31800),
  ];
  return [
    for (var i = 0; i < images; i++) item(MediaKind.image, i),
    for (var i = 0; i < videos; i++) item(MediaKind.video, i),
    for (var i = 0; i < links; i++)
      item(
        MediaKind.link,
        i,
        extra: {
          'title': linkPages[i % linkPages.length].$1,
          'url': linkPages[i % linkPages.length].$2,
        },
      ),
    for (var i = 0; i < files; i++)
      item(
        MediaKind.file,
        i,
        extra: {
          'fileName': fileNames[i % fileNames.length].$1,
          'mimeType': fileNames[i % fileNames.length].$2,
          'sizeBytes': fileNames[i % fileNames.length].$3,
        },
      ),
  ];
}

/// A source over [items] that has loaded them all, as one does after a
/// few pages.
FakeMediaBrowserSource _source(List<MediaItem> items) {
  final source = FakeMediaBrowserSource({
    for (final kind in MediaKind.values)
      kind: [
        for (final item in items)
          if (item.kind == kind) item,
      ],
  });
  for (final kind in MediaKind.values) {
    source.loadMore(kind, pageSize: 1000);
  }
  return source;
}

void main() {
  late FakeChatListClient client;

  setUpAll(() async {
    _out.createSync(recursive: true);
    final loader = FontLoader('GoogleSansFlex');
    for (final weight in ['Regular', 'Medium']) {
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
    if (icons.existsSync()) {
      final iconLoader = FontLoader('MaterialIcons')
        ..addFont(Future.value(ByteData.sublistView(icons.readAsBytesSync())));
      await iconLoader.load();
    }
  });

  setUp(() async {
    client = await setUpFakeChatList('media browser shots');
  });

  tearDown(() {
    ChatDetailsController.debugMediaSource = null;
    tearDownFakeChatList(client);
  });

  void addMember(Room room, String id, String name) => room.setState(
    StrippedStateEvent(
      type: EventTypes.RoomMember,
      content: {'membership': 'join', 'displayname': name},
      senderId: id,
      stateKey: id,
    ),
  );

  /// Fills every thumbnail on screen with a generated picture, keyed by
  /// the cache key the thumbnail asks for.
  Future<void> fillThumbnails(WidgetTester tester) async {
    for (var pass = 0; pass < 2; pass++) {
      final elements = find.byType(MxcImage).evaluate().toList();
      for (final element in elements) {
        final image = element.widget as MxcImage;
        final key = image.cacheKey;
        if (key == null || image.cacheName == null) continue;
        if (MxcImage.isCached(image.cacheName!, key)) continue;
        final bytes = await tester.runAsync(() => _picture(key.hashCode));
        MxcImage.prime(
          cacheName: image.cacheName!,
          cacheKey: key,
          bytes: bytes!,
        );
        (element as StatefulElement).markNeedsBuild();
      }
      await settle(tester);
    }
  }

  Future<void> capture(WidgetTester tester, String name) async {
    final boundary = tester.renderObject<RenderRepaintBoundary>(
      find.byKey(const ValueKey('shot')),
    );
    await tester.runAsync(() async {
      final image = await boundary.toImage(pixelRatio: 2);
      final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
      File(
        '${_out.path}/$name.png',
      ).writeAsBytesSync(bytes!.buffer.asUint8List());
      image.dispose();
    });
  }

  Future<void> show(WidgetTester tester, Widget page) async {
    tester.view.physicalSize = const Size(412 * 2, 915 * 2);
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);
    final prefs = await SharedPreferences.getInstance();
    final router = GoRouter(
      initialLocation: '/page',
      routes: [GoRoute(path: '/page', builder: (_, _) => page)],
    );
    await tester.pumpWidget(
      RepaintBoundary(
        key: const ValueKey('shot'),
        child: Provider<MatrixState>.value(
          value: FakeMatrix(client, prefs),
          child: MaterialApp.router(
            debugShowCheckedModeBanner: false,
            localizationsDelegates: L10n.localizationsDelegates,
            supportedLocales: L10n.supportedLocales,
            routerConfig: router,
            builder: (context, child) => Theme(
              data: FluffyThemes.buildTheme(context, Brightness.dark),
              child: child!,
            ),
          ),
        ),
      ),
    );
    await settle(tester);
    await fillThumbnails(tester);
  }

  Room addGroup() {
    final room = addFakeChat(client, '!crew:x', 'Weekend Crew');
    addFakeBridge(room);
    addFakeSpace(client, '!imessage:x', 'iMessage', [room.id]);
    for (final MapEntry(:key, :value) in _people.entries) {
      addMember(room, key, value);
    }
    addMember(room, client.userID!, 'Me');
    addMember(room, '@imessagebot:x', 'iMessage bridge bot');
    room.setState(
      StrippedStateEvent(
        type: EventTypes.RoomTopic,
        content: {'topic': 'Plans for the cabin trip. Packing list pinned.'},
        senderId: _people.keys.first,
        stateKey: '',
      ),
    );
    room.summary.mJoinedMemberCount = 7;
    return room;
  }

  testWidgets('group details, top and scrolled', (tester) async {
    final room = addGroup();
    ChatDetailsController.debugMediaSource = (room) =>
        _source(_items([room.id]));
    await show(tester, ChatDetails(roomId: room.id));
    await capture(tester, 'details_group_top');

    final scrollable = find.byType(CustomScrollView).first;
    await tester.drag(scrollable, const Offset(0, -700));
    await settle(tester);
    await capture(tester, 'details_group_middle');
    await tester.drag(scrollable, const Offset(0, -3000));
    await settle(tester);
    await capture(tester, 'details_group_bottom');
  });

  testWidgets('bridged direct chat details', (tester) async {
    const ghost = '@gmessages_15550100007:x';
    final room = addFakeChat(client, '!rowan:x', 'Rowan Hale', partner: ghost);
    addFakeBridge(room, bot: '@gmessagesbot:x', network: 'Google Messages');
    addFakeSpace(client, '!gm:x', 'Google Messages', [room.id]);
    ChatDetailsController.debugMediaSource = (room) =>
        _source(_items([room.id], images: 23));
    await show(tester, ChatDetails(roomId: room.id));
    await capture(tester, 'details_bridged_direct_top');
    await tester.drag(
      find.byType(CustomScrollView).first,
      const Offset(0, -3000),
    );
    await settle(tester);
    await capture(tester, 'details_bridged_direct_bottom');
  });

  Future<(String, List<String>)> addLinkedChat() async {
    final imessage = addFakeChat(
      client,
      '!rowan-im:x',
      'Rowan Hale',
      partner: '@imessage_tel=3a+15550100007:x',
    );
    final gmessages = addFakeChat(
      client,
      '!rowan-gm:x',
      'Rowan Hale',
      partner: '@gmessages_15550100007:x',
    );
    addFakeSpace(client, '!imessage:x', 'iMessage', [imessage.id]);
    addFakeSpace(client, '!gm:x', 'Google Messages', [gmessages.id]);
    for (final room in [imessage, gmessages]) {
      for (final MapEntry(:key, :value) in _people.entries) {
        addMember(room, key, value);
      }
    }
    final id = await mergeRooms(client, [imessage.id, gmessages.id]);
    return (id, [imessage.id, gmessages.id]);
  }

  testWidgets('media browser of a linked chat', (tester) async {
    final (contactId, rooms) = (await tester.runAsync(addLinkedChat))!;
    final source = _source(_items(rooms));
    addTearDown(source.dispose);
    await show(tester, MediaBrowserPage(contactId: contactId, source: source));
    await capture(tester, 'media_overview_linked_top');
    await tester.drag(
      find.byType(CustomScrollView).first,
      const Offset(0, -600),
    );
    await settle(tester);
    await fillThumbnails(tester);
    await capture(tester, 'media_overview_linked_links');
  });

  testWidgets('media browser, all images', (tester) async {
    final room = addGroup();
    final source = _source(_items([room.id]));
    addTearDown(source.dispose);
    await show(
      tester,
      MediaBrowserPage(
        roomId: room.id,
        source: source,
        initialKind: MediaKind.image,
      ),
    );
    await capture(tester, 'media_see_all_images');
  });

  testWidgets('media browser, files', (tester) async {
    final room = addGroup();
    final source = _source(_items([room.id]));
    addTearDown(source.dispose);
    await show(
      tester,
      MediaBrowserPage(
        roomId: room.id,
        source: source,
        initialKind: MediaKind.file,
      ),
    );
    await capture(tester, 'media_see_all_files');
  });
}

/// Links [roomIds] into one contact, outside the test's fake clock.
Future<String> mergeRooms(Client client, List<String> roomIds) =>
    MergedContactsStore.forClient(client).merge(roomIds);

Future<void> settle(WidgetTester tester) async {
  for (var i = 0; i < 8; i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 30)),
    );
    await tester.pump(const Duration(milliseconds: 60));
  }
}
