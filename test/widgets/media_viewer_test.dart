// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

// ignore_for_file: implementation_imports, depend_on_referenced_packages

import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pages/image_viewer/image_viewer.dart';
import 'package:fluffychat/pages/image_viewer/image_viewer_view.dart';
import 'package:fluffychat/utils/room_features.dart';
import 'package:fluffychat/widgets/matrix.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:matrix/matrix.dart';
import 'package:matrix/src/models/timeline_chunk.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../pages/chat_list/chat_list_fakes.dart';
import '../utils/room_features_fixtures.dart';

void main() {
  late FakeChatListClient client;
  late FakeChatListRoom room;

  // The phone's layout, whatever the machine running the tests.
  setUpAll(() => ImageViewer.debugDesktopLayout = false);
  tearDownAll(() => ImageViewer.debugDesktopLayout = null);

  setUp(() async {
    client = await setUpFakeChatList('media viewer');
    room = addFakeChat(client, '!mia:x', 'Mia', partner: '@mia:x');
  });

  tearDown(() => tearDownFakeChatList(client));

  /// Lets the database and media requests catch up.
  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 4; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 30)),
      );
      await tester.pump(const Duration(milliseconds: 150));
    }
  }

  Event picture(int i) => Event(
    content: {
      'msgtype': MessageTypes.Image,
      'body': 'IMG_$i.jpg',
      'url': 'mxc://x/picture$i',
      'info': {'w': 400, 'h': 300, 'mimetype': 'image/jpeg'},
    },
    type: EventTypes.Message,
    eventId: '\$picture$i',
    senderId: '@mia:x',
    originServerTs: DateTime(2026, 11, 27, 9, i),
    room: room,
  );

  final replied = <String>[];
  final shownInChat = <String>[];

  /// Opens the viewer on the middle of three pictures, in a chat that can
  /// answer and scroll to them.
  Future<ImageViewerController> open(WidgetTester tester) async {
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 2.625;
    addTearDown(tester.view.reset);
    replied.clear();
    shownInChat.clear();
    final prefs = await SharedPreferences.getInstance();
    // Newest first, as a timeline holds them.
    final events = [picture(3), picture(2), picture(1)];
    final timeline = Timeline(
      room: room,
      chunk: TimelineChunk(events: events),
    );
    await tester.pumpWidget(
      Provider<MatrixState>.value(
        value: FakeMatrix(client, prefs),
        child: MaterialApp(
          localizationsDelegates: L10n.localizationsDelegates,
          supportedLocales: L10n.supportedLocales,
          home: Builder(
            builder: (context) => Scaffold(
              body: Center(
                child: TextButton(
                  onPressed: () => Navigator.of(context).push(
                    PageRouteBuilder<void>(
                      opaque: false,
                      pageBuilder: (_, _, _) => ImageViewer(
                        events[1],
                        timeline: timeline,
                        outerContext: context,
                        onReply: (e) => replied.add(e.eventId),
                        onShowInChat: (e) => shownInChat.add(e.eventId),
                      ),
                    ),
                  ),
                  child: const Text('open'),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await settle(tester);
    await tester.tap(find.text('open'));
    await settle(tester);
    return tester.state<ImageViewerController>(find.byType(ImageViewer));
  }

  /// Lets a single tap through once it can no longer be a double tap.
  Future<void> tapOnce(WidgetTester tester, Offset at) async {
    await tester.tapAt(at);
    await tester.pump(const Duration(milliseconds: 400));
    await settle(tester);
  }

  Offset middle(WidgetTester tester) =>
      tester.getCenter(find.byType(ImageViewer));

  testWidgets('pages through the chat media oldest first, from the tapped '
      'one', (tester) async {
    final viewer = await open(tester);
    expect(viewer.allEvents.map((e) => e.eventId), [
      '\$picture1',
      '\$picture2',
      '\$picture3',
    ]);
    expect(viewer.currentIndex, 1);

    await tester.fling(find.byType(PageView), const Offset(-600, 0), 2000);
    await settle(tester);
    expect(viewer.currentIndex, 2);

    await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
    await settle(tester);
    expect(viewer.currentIndex, 1);
  });

  testWidgets('the thumbnail strip shows every picture and jumps to one', (
    tester,
  ) async {
    final viewer = await open(tester);
    final strip = find.byType(MediaThumbnailStrip);
    expect(strip, findsOneWidget);
    final thumbs = find.descendant(
      of: strip,
      matching: find.byType(GestureDetector),
    );
    expect(thumbs, findsNWidgets(3));
    await tester.tap(thumbs.first);
    await settle(tester);
    expect(viewer.currentIndex, 0);
  });

  testWidgets('a tap hides the bars and another brings them back', (
    tester,
  ) async {
    await open(tester);
    final close = find.byTooltip('Close');
    expect(close.hitTestable(), findsOneWidget);

    await tapOnce(tester, middle(tester));
    expect(close.hitTestable(), findsNothing);

    await tapOnce(tester, middle(tester));
    expect(close.hitTestable(), findsOneWidget);
  });

  testWidgets('a long drag down closes the viewer, a short one does not', (
    tester,
  ) async {
    await open(tester);
    await tester.timedDragFrom(
      middle(tester),
      const Offset(0, 60),
      const Duration(milliseconds: 600),
    );
    await settle(tester);
    expect(find.byType(ImageViewer), findsOneWidget);

    await tester.timedDragFrom(
      middle(tester),
      const Offset(0, 320),
      const Duration(milliseconds: 600),
    );
    await settle(tester);
    expect(find.byType(ImageViewer), findsNothing);
  });

  testWidgets('Escape closes the viewer', (tester) async {
    await open(tester);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await settle(tester);
    expect(find.byType(ImageViewer), findsNothing);
  });

  testWidgets('the actions are there and act on the picture shown', (
    tester,
  ) async {
    await open(tester);
    for (final label in ['Download', 'Reply', 'Forward', 'More']) {
      expect(
        find.byWidgetPredicate(
          (w) => w is Tooltip && (w.message ?? '').startsWith(label),
        ),
        findsWidgets,
        reason: label,
      );
    }

    await tester.tap(find.byTooltip('More'));
    await settle(tester);
    await tester.tap(find.text('Show in chat'));
    await settle(tester);
    expect(shownInChat, ['\$picture2']);
    expect(find.byType(ImageViewer), findsNothing);
  });

  testWidgets('reply answers the picture shown', (tester) async {
    await open(tester);
    await tester.tap(find.byTooltip('Reply'));
    await settle(tester);
    expect(replied, ['\$picture2']);
    expect(find.byType(ImageViewer), findsNothing);
  });

  testWidgets('Reply is left out where the bridge takes no replies', (
    tester,
  ) async {
    room.setState(
      Event(
        type: RoomFeatures.eventType,
        content: googleMessagesSmsFeatures,
        eventId: r'$features',
        senderId: '@bridgebot:x',
        originServerTs: DateTime(2026, 12, 3),
        stateKey: 'fi.mau.gmessages://sms',
        room: room,
      ),
    );
    await open(tester);
    expect(find.byTooltip('Reply'), findsNothing);
    expect(find.byTooltip('Forward'), findsWidgets);
  });

  group('pinch and the drag down to close', () {
    /// How far the picture shown is zoomed in, 1 when it fits.
    double scaleOf(WidgetTester tester) => tester
        .state<ZoomableMediaState>(find.byKey(const ValueKey('\$picture2')))
        .transform
        .value
        .getMaxScaleOnAxis();

    /// Moves [gesture] by [by] in [steps] frames.
    Future<void> moveBy(
      WidgetTester tester,
      TestGesture gesture,
      Offset by, {
      int steps = 6,
    }) async {
      for (var i = 0; i < steps; i++) {
        await gesture.moveBy(by / steps.toDouble());
        await tester.pump(const Duration(milliseconds: 16));
      }
    }

    testWidgets('a pinch whose first finger slid down first still zooms', (
      tester,
    ) async {
      final viewer = await open(tester);
      final at = middle(tester);
      final first = await tester.createGesture(pointer: 1);
      final second = await tester.createGesture(pointer: 2);
      await first.down(at - const Offset(60, 0));
      await tester.pump();
      // Past the touch slop downwards before the second finger lands, as a
      // hand settling onto the screen does.
      await moveBy(tester, first, const Offset(0, 30));
      await second.down(at + const Offset(60, 30));
      await tester.pump();
      await moveBy(tester, first, const Offset(-80, 0));
      await moveBy(tester, second, const Offset(80, 0));
      await first.up();
      await second.up();
      await settle(tester);

      expect(scaleOf(tester), greaterThan(1.2), reason: 'the pinch zoomed');
      expect(viewer.dragOffset, 0, reason: 'no drag to close under way');
      expect(find.byType(ImageViewer), findsOneWidget);
    });

    testWidgets('a second finger on a drag down under way puts the picture '
        'back and zooms', (tester) async {
      final viewer = await open(tester);
      final at = middle(tester);
      final first = await tester.createGesture(pointer: 1);
      final second = await tester.createGesture(pointer: 2);
      await first.down(at - const Offset(60, 0));
      await tester.pump();
      await moveBy(tester, first, const Offset(0, 80));
      expect(viewer.dragOffset, greaterThan(0), reason: 'dragging to close');

      await second.down(at + const Offset(60, 80));
      await tester.pump();
      await moveBy(tester, first, const Offset(-80, 0));
      await moveBy(tester, second, const Offset(80, 0));
      await first.up();
      await second.up();
      await settle(tester);

      expect(scaleOf(tester), greaterThan(1.2), reason: 'the pinch zoomed');
      expect(viewer.dragOffset, 0, reason: 'the picture went back');
      expect(find.byType(ImageViewer), findsOneWidget);
    });

    testWidgets('a pinch drifting down zooms and does not close', (
      tester,
    ) async {
      final viewer = await open(tester);
      final at = middle(tester);
      final first = await tester.createGesture(pointer: 1);
      final second = await tester.createGesture(pointer: 2);
      await first.down(at - const Offset(60, 0));
      await second.down(at + const Offset(60, 0));
      await tester.pump();
      // Both fingers spread a little and drift down together, more down
      // than apart at first.
      for (var i = 0; i < 12; i++) {
        await first.moveBy(const Offset(-4, 6));
        await second.moveBy(const Offset(4, 6));
        await tester.pump(const Duration(milliseconds: 16));
      }
      await moveBy(tester, first, const Offset(-60, 0));
      await moveBy(tester, second, const Offset(60, 0));
      await first.up();
      await second.up();
      await settle(tester);

      expect(scaleOf(tester), greaterThan(1.2), reason: 'the pinch zoomed');
      expect(viewer.dragOffset, 0, reason: 'no drag to close under way');
      expect(find.byType(ImageViewer), findsOneWidget);
    });

    testWidgets('a one finger drag down on a zoomed picture pans it', (
      tester,
    ) async {
      final viewer = await open(tester);
      final at = middle(tester);
      await tester.tapAt(at);
      await tester.pump(const Duration(milliseconds: 50));
      await tester.tapAt(at);
      await settle(tester);
      expect(viewer.zoomed, isTrue);
      final zoomed = tester
          .state<ZoomableMediaState>(find.byKey(const ValueKey('\$picture2')))
          .transform
          .value
          .clone();

      await tester.timedDragFrom(
        at,
        const Offset(0, 320),
        const Duration(milliseconds: 600),
      );
      await settle(tester);

      expect(find.byType(ImageViewer), findsOneWidget);
      expect(viewer.dragOffset, 0);
      final panned = tester
          .state<ZoomableMediaState>(find.byKey(const ValueKey('\$picture2')))
          .transform
          .value;
      expect(panned.getTranslation().y, greaterThan(zoomed.getTranslation().y));
    });
  });
}
