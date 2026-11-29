// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

// ignore_for_file: implementation_imports, depend_on_referenced_packages

import 'dart:io';
import 'dart:ui' as ui;

import 'package:fluffychat/config/setting_keys.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pages/chat/events/image_bubble.dart';
import 'package:fluffychat/pages/chat/events/media_caption.dart';
import 'package:fluffychat/pages/chat/events/media_sending_indicator.dart';
import 'package:fluffychat/pages/chat/events/message.dart';
import 'package:fluffychat/pages/chat/status_mark.dart';
import 'package:fluffychat/widgets/matrix.dart';
import 'package:fluffychat/widgets/mxc_image.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:matrix/matrix.dart';
import 'package:matrix/src/models/timeline_chunk.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../utils/message_search/search_test_client.dart';
import '../utils/pending_media_fixtures.dart';

class _FakeMatrix extends MatrixState {
  final Client fakeClient;

  _FakeMatrix(this.fakeClient);

  @override
  Client get client => fakeClient;
}

/// A photo or video the user sends is a bubble of its own: the media with
/// no colour, border or padding around it, and its caption a text bubble
/// under it. While it uploads it shows one loader, the ring on the media.
/// Set `SEND_FIX_SHOTS` to a directory to have each case written there as a
/// PNG.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Client client;
  late Room room;
  const green = Color(0xFF34C759);

  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    await AppSettings.init(loadWebConfigFile: false);
    client = await createSearchTestClient();
    room = client.rooms.firstWhere((room) => !room.isSpace);
  });

  Event image(
    String id, {
    String? caption,
    EventStatus status = EventStatus.synced,
  }) {
    MxcImage.prime(
      cacheName: room.id,
      cacheKey: id,
      bytes: previewJpeg(width: 200, height: 200),
    );
    return Event(
      content: {
        'msgtype': MessageTypes.Image,
        'body': caption ?? 'cat.gif',
        'filename': 'cat.gif',
        'url': 'mxc://example.org/cat',
        'info': {'mimetype': 'image/gif', 'w': 200, 'h': 200, 'size': 100},
      },
      type: EventTypes.Message,
      eventId: id,
      senderId: client.userID!,
      originServerTs: DateTime(2026, 11, 29, 15, 42),
      status: status,
      room: room,
    );
  }

  final shotKey = GlobalKey();

  Future<void> pump(WidgetTester tester, Event event) async {
    tester.view.physicalSize = const Size(900, 700);
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);
    final timeline = Timeline(
      room: room,
      chunk: TimelineChunk(events: [event]),
    );
    await tester.pumpWidget(
      Provider<MatrixState>.value(
        value: _FakeMatrix(client),
        child: MaterialApp(
          theme: ThemeData(brightness: Brightness.dark),
          localizationsDelegates: L10n.localizationsDelegates,
          supportedLocales: L10n.supportedLocales,
          home: Scaffold(
            body: RepaintBoundary(
              key: shotKey,
              child: ColoredBox(
                color: const Color(0xFF101014),
                child: Align(
                  alignment: Alignment.bottomCenter,
                  child: Message(
                    event,
                    bigEmojis: const {},
                    onSelect: (_) {},
                    selected: false,
                    longPressSelect: false,
                    timeRevealed: false,
                    onToggleTime: (_) {},
                    showDeliveryStatus: false,
                    onInfoTab: (_) {},
                    scrollToEventId: (_) {},
                    onSwipe: () {},
                    onMention: () {},
                    onEdit: () {},
                    enterThread: null,
                    singleSelected: false,
                    hideReactionPicker: true,
                    timeline: timeline,
                    networkColor: green,
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    // Not pumpAndSettle: a sending ring spins for ever.
    for (var i = 0; i < 8; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 80)),
      );
      await tester.pump(const Duration(milliseconds: 250));
    }
  }

  Future<void> shot(WidgetTester tester, String name) async {
    final dir = Platform.environment['SEND_FIX_SHOTS'];
    if (dir == null) return;
    await tester.runAsync(() async {
      final boundary =
          shotKey.currentContext!.findRenderObject()! as RenderRepaintBoundary;
      final picture = await boundary.toImage(pixelRatio: 2);
      final data = await picture.toByteData(format: ui.ImageByteFormat.png);
      await Directory(dir).create(recursive: true);
      await File('$dir/$name.png').writeAsBytes(data!.buffer.asUint8List());
    });
  }

  /// The coloured boxes between [widget] and the top of the message.
  List<Widget> coloured(Finder of) => find
      .ancestor(
        of: of,
        matching: find.byWidgetPredicate((w) {
          if (w is! Container) return false;
          final decoration = w.decoration;
          return decoration is BoxDecoration &&
              decoration.color != null &&
              decoration.color!.a > 0;
        }),
      )
      .evaluate()
      .map((e) => e.widget)
      .toList();

  testWidgets('a photo with a caption is a photo in no bubble and a text '
      'bubble of its own', (tester) async {
    await pump(tester, image(r'$captioned', caption: 'Anyone else?'));
    await shot(tester, 'captioned-photo');

    expect(find.byType(ImageBubble), findsOneWidget);
    expect(coloured(find.byType(ImageBubble)), isEmpty);
    expect(find.byType(MediaCaption), findsOneWidget);
    expect(find.text('Anyone else?', findRichText: true), findsOneWidget);
    // The caption bubble is the only thing in the network's colour.
    final captionBubble = find.descendant(
      of: find.byType(MediaCaption),
      matching: find.byWidgetPredicate(
        (w) =>
            w is DecoratedBox &&
            (w.decoration as BoxDecoration).color == green,
      ),
    );
    expect(captionBubble, findsOneWidget);
    // The picture has no border around it.
    expect(
      find.descendant(
        of: find.byType(ImageBubble),
        matching: find.byWidgetPredicate(
          (w) =>
              w is Material &&
              w.shape is RoundedRectangleBorder &&
              (w.shape! as RoundedRectangleBorder).side != BorderSide.none,
        ),
      ),
      findsNothing,
    );
  });

  testWidgets('a photo without a caption has no bubble and no caption', (
    tester,
  ) async {
    await pump(tester, image(r'$plain'));
    await shot(tester, 'plain-photo');
    expect(coloured(find.byType(ImageBubble)), isEmpty);
    expect(find.byType(MediaCaption), findsNothing);
  });

  testWidgets('a photo being sent shows the ring and no second loader', (
    tester,
  ) async {
    await pump(tester, image(r'$sending', status: EventStatus.sending));
    await shot(tester, 'sending-photo');
    expect(find.byType(MediaProgressDisc), findsOneWidget);
    expect(find.byType(StatusMark), findsNothing);
  });

  testWidgets('a sending text message still shows its mark', (tester) async {
    await pump(
      tester,
      Event(
        content: {'msgtype': 'm.text', 'body': 'Hello'},
        type: EventTypes.Message,
        eventId: r'$text',
        senderId: client.userID!,
        originServerTs: DateTime(2026, 11, 29, 15, 42),
        status: EventStatus.sending,
        room: room,
      ),
    );
    expect(find.byType(StatusMark), findsOneWidget);
  });
}
