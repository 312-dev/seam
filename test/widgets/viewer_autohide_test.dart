// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

// The platform interface comes in with video_player, which this fakes.
// ignore_for_file: depend_on_referenced_packages, implementation_imports

import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pages/image_viewer/image_viewer.dart';
import 'package:fluffychat/pages/image_viewer/video_player.dart';
import 'package:fluffychat/widgets/matrix.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:matrix/matrix.dart';
import 'package:matrix/src/models/timeline_chunk.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:video_player/video_player.dart';
import 'package:video_player_platform_interface/video_player_platform_interface.dart';

import '../pages/chat_list/chat_list_fakes.dart';
import '../utils/windows_like_video_platform.dart';

void main() {
  late FakeChatListClient client;
  late FakeChatListRoom room;

  setUp(() async {
    client = await setUpFakeChatList('viewer autohide');
    room = addFakeChat(client, '!mia:x', 'Mia', partner: '@mia:x');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('window_manager'),
          (call) async => call.method == 'isMaximized' ? false : null,
        );
    VideoPlayerPlatform.instance = WindowsLikeVideoPlatform();
    EventVideoPlayer.load = (event, onProgress) async {
      final controller = VideoPlayerController.networkUrl(
        Uri.parse('https://x/${event.eventId}.mp4'),
      );
      await controller.initialize();
      return controller;
    };
  });

  tearDown(() {
    ImageViewer.debugDesktopLayout = null;
    EventVideoPlayer.load = videoControllerForEvent;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(const MethodChannel('window_manager'), null);
    tearDownFakeChatList(client);
  });

  Event media(int i, String type) => Event(
    content: {
      'msgtype': type,
      'body': 'm$i',
      'url': 'mxc://x/m$i',
      'info': type == MessageTypes.Video
          ? {'w': 1080, 'h': 1920, 'mimetype': 'video/mp4'}
          : {'w': 4000, 'h': 3000, 'mimetype': 'image/jpeg'},
    },
    type: EventTypes.Message,
    eventId: '\$m$i',
    senderId: '@mia:x',
    originServerTs: DateTime(2026, 11, 27, 9, i),
    room: room,
  );

  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 4; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 30)),
      );
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  /// Lets [seconds] pass a frame at a time, as a timer and the fades need.
  Future<void> wait(WidgetTester tester, double seconds) async {
    for (var i = 0; i < seconds * 20; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
  }

  /// The viewer open on item [start] of a picture, a video and a picture,
  /// on a phone or, with [desktop], in a window.
  Future<ImageViewerController> open(
    WidgetTester tester, {
    required bool desktop,
    int start = 0,
  }) async {
    ImageViewer.debugDesktopLayout = desktop;
    if (desktop) {
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1;
    } else {
      tester.view.physicalSize = const Size(1080, 2400);
      tester.view.devicePixelRatio = 2.625;
    }
    addTearDown(tester.view.reset);
    final prefs = await SharedPreferences.getInstance();
    // Newest first, as a timeline holds them.
    final events = [
      media(3, MessageTypes.Image),
      media(2, MessageTypes.Video),
      media(1, MessageTypes.Image),
    ];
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
                  onPressed: () => showImageViewer(
                    context,
                    events[2 - start],
                    timeline: timeline,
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

  Future<void> finish(WidgetTester tester) async {
    for (final player in tester.widgetList<VideoPlayer>(
      find.byType(VideoPlayer),
    )) {
      await player.controller.pause();
    }
    await finishFakeChatList(tester, client);
  }

  Finder bars() => find.byTooltip('Close').hitTestable();

  Offset middle(WidgetTester tester) =>
      tester.getCenter(find.byType(ImageViewer));

  /// A single tap, let through once it can no longer be a double tap.
  Future<void> tapOnce(WidgetTester tester, Offset at) async {
    await tester.tapAt(at);
    await wait(tester, 0.5);
  }

  group('phone', () {
    testWidgets('the bars hide a few seconds after opening, and a tap brings '
        'them back', (tester) async {
      await open(tester, desktop: false);
      expect(bars(), findsOneWidget);
      await wait(tester, 4);
      expect(bars(), findsNothing);
      await tapOnce(tester, middle(tester));
      expect(bars(), findsOneWidget);
      await wait(tester, 4);
      expect(bars(), findsNothing);
      await finish(tester);
    });

    testWidgets('a tap on the shown bars hides them', (tester) async {
      await open(tester, desktop: false);
      await tapOnce(tester, middle(tester));
      expect(bars(), findsNothing);
      await finish(tester);
    });

    testWidgets('a playing video hides its controls with the bars; paused, '
        'they stay', (tester) async {
      final viewer = await open(tester, desktop: false, start: 1);
      await settle(tester);
      expect(viewer.currentVideo?.value.isPlaying, isTrue);
      await wait(tester, 4);
      expect(bars(), findsNothing);
      expect(
        find.byKey(const ValueKey('viewer-scrubber')).hitTestable(),
        findsNothing,
      );

      await tapOnce(tester, middle(tester));
      expect(
        find.byKey(const ValueKey('viewer-scrubber')).hitTestable(),
        findsOneWidget,
      );
      await viewer.currentVideo!.pause();
      await wait(tester, 5);
      expect(bars(), findsOneWidget);
      await finish(tester);
    });

    testWidgets('a pinch hides the bars, a double tap still zooms', (
      tester,
    ) async {
      final viewer = await open(tester, desktop: false);
      final centre = middle(tester);
      final a = await tester.startGesture(centre - const Offset(20, 0));
      final b = await tester.startGesture(centre + const Offset(20, 0));
      for (var i = 0; i < 6; i++) {
        await a.moveBy(const Offset(-15, 0));
        await b.moveBy(const Offset(15, 0));
        await tester.pump(const Duration(milliseconds: 16));
      }
      await a.up();
      await b.up();
      await wait(tester, 0.5);
      expect(bars(), findsNothing);

      // Back to the fitted picture, then a double tap zooms in.
      await tester.tapAt(centre);
      await tester.pump(const Duration(milliseconds: 50));
      await tester.tapAt(centre);
      await wait(tester, 0.5);
      await tester.tapAt(centre);
      await tester.pump(const Duration(milliseconds: 50));
      await tester.tapAt(centre);
      await wait(tester, 0.5);
      expect(viewer.zoomed, isTrue);
      await finish(tester);
    });
  });

  group('desktop', () {
    Future<TestGesture> mouseAt(WidgetTester tester, Offset at) async {
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: at - const Offset(5, 5));
      await mouse.moveTo(at);
      await tester.pump();
      return mouse;
    }

    testWidgets('on a photo the bars and the filmstrip hide once the mouse '
        'rests', (tester) async {
      await open(tester, desktop: true);
      final mouse = await mouseAt(tester, const Offset(640, 400));
      await wait(tester, 3.5);
      expect(bars(), findsNothing);
      expect(
        find.byKey(const ValueKey('viewer-filmstrip')).hitTestable(),
        findsNothing,
      );
      await mouse.moveTo(const Offset(650, 410));
      await wait(tester, 0.5);
      expect(bars(), findsOneWidget);
      await mouse.removePointer();
      await finish(tester);
    });

    testWidgets('a mouse resting on the bottom band beside the controls does '
        'not hold the bars', (tester) async {
      await open(tester, desktop: true, start: 1);
      final mouse = await mouseAt(tester, const Offset(40, 770));
      await wait(tester, 3.5);
      expect(bars(), findsNothing);
      await mouse.removePointer();
      await finish(tester);
    });

    testWidgets('an arrow that goes away under the mouse does not hold the '
        'bars', (tester) async {
      final viewer = await open(tester, desktop: true, start: 1);
      final arrow = tester.getCenter(find.byTooltip('Next'));
      final mouse = await mouseAt(tester, arrow);
      await tester.tapAt(arrow, kind: PointerDeviceKind.mouse);
      await wait(tester, 0.6);
      expect(viewer.currentIndex, 2);
      expect(find.byTooltip('Next'), findsNothing);
      await wait(tester, 3.5);
      expect(bars(), findsNothing);
      await mouse.removePointer();
      await finish(tester);
    });

    testWidgets('a paused video keeps its controls', (tester) async {
      final viewer = await open(tester, desktop: true, start: 1);
      await settle(tester);
      final mouse = await mouseAt(tester, const Offset(640, 300));
      await viewer.currentVideo!.pause();
      await wait(tester, 3.5);
      expect(bars(), findsOneWidget);
      await viewer.currentVideo!.play();
      await mouse.moveTo(const Offset(645, 305));
      await wait(tester, 3.5);
      expect(bars(), findsNothing);
      await mouse.removePointer();
      await finish(tester);
    });
  });
}
