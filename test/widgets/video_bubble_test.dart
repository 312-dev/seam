// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

// The platform interface comes in with video_player, which this fakes.
// ignore_for_file: depend_on_referenced_packages

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:fluffychat/config/setting_keys.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pages/chat/events/video_player.dart';
import 'package:fluffychat/pages/image_viewer/image_viewer.dart';
import 'package:fluffychat/utils/matrix_sdk_extensions/event_extension.dart';
import 'package:fluffychat/utils/pending_media.dart';
import 'package:fluffychat/utils/video_file_cache.dart';
import 'package:fluffychat/utils/video_poster.dart';
import 'package:fluffychat/utils/video_prefetcher.dart';
import 'package:fluffychat/widgets/blur_hash.dart';
import 'package:fluffychat/widgets/mxc_image.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:matrix/matrix.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:video_player/video_player.dart';
import 'package:video_player_platform_interface/video_player_platform_interface.dart';

import '../utils/download_progress_fixtures.dart';
import '../utils/message_search/search_test_client.dart';
import '../utils/pending_media_fixtures.dart';

/// Plays nothing, reporting a ready video of [size] and recording the calls
/// the bubble makes.
class _FakeVideoPlayerPlatform extends VideoPlayerPlatform {
  Size size = const Size(1920, 1080);
  final calls = <String>[];
  final _events = <int, StreamController<VideoEvent>>{};
  var _nextId = 0;

  @override
  Future<void> init() async {}

  @override
  Future<int?> createWithOptions(VideoCreationOptions options) async {
    final id = _nextId++;
    final events = StreamController<VideoEvent>();
    _events[id] = events;
    events.add(
      VideoEvent(
        eventType: VideoEventType.initialized,
        size: size,
        duration: const Duration(seconds: 30),
      ),
    );
    return id;
  }

  @override
  Stream<VideoEvent> videoEventsFor(int playerId) => _events[playerId]!.stream;

  @override
  Future<void> dispose(int playerId) async => _events.remove(playerId)?.close();

  @override
  Future<void> setLooping(int playerId, bool looping) async {}

  @override
  Future<void> play(int playerId) async => calls.add('play');

  @override
  Future<void> pause(int playerId) async => calls.add('pause');

  @override
  Future<void> setVolume(int playerId, double volume) async =>
      calls.add('volume $volume');

  @override
  Future<void> setPlaybackSpeed(int playerId, double speed) async {}

  @override
  Future<void> seekTo(int playerId, Duration position) async {}

  @override
  Future<Duration> getPosition(int playerId) async => Duration.zero;

  @override
  Widget buildViewWithOptions(VideoViewOptions options) =>
      const ColoredBox(color: Colors.black);

  @override
  Future<void> setMixWithOthers(bool mixWithOthers) async {}
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Client client;
  late Room room;
  late _FakeVideoPlayerPlatform platform;

  // The phone's layout, whatever the machine running the tests.
  tearDownAll(() => ImageViewer.debugDesktopLayout = null);

  setUpAll(() async {
    ImageViewer.debugDesktopLayout = false;
    // Blur hashes stand in for posters, which would need a real file.
    SharedPreferences.setMockInitialValues({
      AppSettings.showThumbnailsInTimeline.key: false,
      // The background download is tested on its own; the bubble tests hand
      // it a fake where they need one.
      AppSettings.autoDownloadVideos.key: 'never',
    });
    await AppSettings.init(loadWebConfigFile: false);
    client = await createSearchTestClient();
    room = client.rooms.firstWhere((room) => !room.isSpace);
  });

  setUp(() {
    platform = _FakeVideoPlayerPlatform();
    VideoPlayerPlatform.instance = platform;
  });

  /// A video message as a phone sends a portrait clip: raw landscape frame
  /// sizes in `info`, the upright shape in the thumbnail's info.
  Event videoEvent({
    required int w,
    required int h,
    Map<String, Object?>? thumbnailInfo,
    String? thumbnailUrl,
  }) => Event(
    content: {
      'msgtype': MessageTypes.Video,
      'body': 'clip.mp4',
      'url': 'mxc://example.org/clip',
      'info': {
        'w': w,
        'h': h,
        'duration': 5000,
        'mimetype': 'video/mp4',
        'thumbnail_info': ?thumbnailInfo,
        'thumbnail_url': ?thumbnailUrl,
      },
    },
    type: EventTypes.Message,
    eventId: '\$video${w}x$h',
    senderId: client.userID!,
    originServerTs: DateTime(2026, 11, 27),
    room: room,
  );

  var loads = 0;
  Future<VideoPlayerController> fakeLoad(
    Event event,
    void Function(double?) onProgress,
  ) async {
    loads++;
    final controller = VideoPlayerController.networkUrl(
      Uri.parse('https://example.org/clip.mp4'),
    );
    await controller.initialize();
    return controller;
  }

  Future<void> pumpBubble(
    WidgetTester tester,
    Event event, {
    Future<double?> Function(Event)? measureThumbnail,
    VideoPrefetch Function(Event)? prefetch,
    Future<double?> Function(Uint8List)? measurePoster,
    Future<VideoPlayerController> Function(Event, void Function(double?))?
    loadController,
  }) async {
    loads = 0;
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: L10n.localizationsDelegates,
        supportedLocales: L10n.supportedLocales,
        home: Scaffold(
          body: Center(
            child: EventVideoPlayer(
              event,
              playInline: true,
              loadController: loadController ?? fakeLoad,
              measureThumbnail: measureThumbnail,
              prefetch: prefetch,
              measurePoster: measurePoster,
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  // The bubble's own InkWell; its buttons hold more inside it.
  Finder bubble() => find
      .descendant(
        of: find.byType(EventVideoPlayer),
        matching: find.byType(InkWell),
      )
      .first;

  Size bubbleSize(WidgetTester tester) => tester.getSize(bubble());

  group('videoBubbleSize', () {
    test('a portrait video gets a portrait bubble', () {
      expect(videoBubbleSize(9 / 16), const Size(180, 320));
    });

    test('a landscape video gets a landscape bubble', () {
      expect(videoBubbleSize(16 / 9), const Size(280, 157.5));
    });

    test('extreme shapes are clamped', () {
      expect(videoBubbleSize(1 / 10).width, closeTo(320 * 9 / 21, 0.01));
      expect(videoBubbleSize(10).height, closeTo(280 * 9 / 21, 0.01));
    });
  });

  testWidgets('a portrait clip sent as rotated landscape frames is portrait', (
    tester,
  ) async {
    await pumpBubble(
      tester,
      videoEvent(w: 3840, h: 2160, thumbnailInfo: {'w': 1080, 'h': 1920}),
    );
    expect(bubbleSize(tester), const Size(180, 320));
  });

  testWidgets('a portrait clip takes the shape of its thumbnail image when '
      'the thumbnail info has no size', (tester) async {
    // As Seam sent it: the raw landscape frame size, and a portrait
    // thumbnail whose info carries no size.
    await AppSettings.showThumbnailsInTimeline.setItem(true);
    addTearDown(() => AppSettings.showThumbnailsInTimeline.setItem(false));
    final measured = <String>[];
    await pumpBubble(
      tester,
      videoEvent(
        w: 3840,
        h: 2160,
        thumbnailInfo: {'mimetype': 'image/jpeg', 'size': 210559},
        thumbnailUrl: 'mxc://example.org/thumb',
      ),
      measureThumbnail: (event) async {
        measured.add(event.eventId);
        return 2160 / 3840;
      },
    );
    expect(measured, hasLength(1));
    expect(bubbleSize(tester), const Size(180, 320));
    expect(loads, 0);
  });

  testWidgets('a thumbnail with a size in its info is not measured', (
    tester,
  ) async {
    await AppSettings.showThumbnailsInTimeline.setItem(true);
    addTearDown(() => AppSettings.showThumbnailsInTimeline.setItem(false));
    var measured = 0;
    await pumpBubble(
      tester,
      videoEvent(
        w: 1920,
        h: 1080,
        thumbnailInfo: {'w': 640, 'h': 360},
        thumbnailUrl: 'mxc://example.org/thumb2',
      ),
      measureThumbnail: (event) async {
        measured++;
        return 1;
      },
    );
    expect(measured, 0);
    expect(bubbleSize(tester), const Size(280, 157.5));
  });

  testWidgets('a bridge\'s video with no thumbnail, size or blur hash keeps '
      'the placeholder\'s shape and picture, not the generic blur', (
    tester,
  ) async {
    // What mautrix-gmessages' edit brings for a video it had sent as a
    // placeholder: only the file and the debug data the placeholder had.
    final event = Event(
      content: {
        'msgtype': MessageTypes.Video,
        'body': 'clip.mp4',
        'url': 'mxc://example.org/clip',
        'info': {'mimetype': 'video/mp4', 'size': 12815071},
        PendingMedia.rawDebugDataKey: rawDebugData([
          mediaContent(
            name: 'clip.mp4',
            mimeType: 'video/mp4',
            width: 1080,
            height: 1920,
            preview: previewJpeg(width: 36, height: 63),
          ),
        ]),
      },
      type: EventTypes.Message,
      eventId: r'$bridgevideo',
      senderId: client.userID!,
      originServerTs: DateTime(2026, 11, 29),
      room: room,
    );
    await pumpBubble(tester, event);
    expect(bubbleSize(tester), const Size(180, 320));
    expect(find.byType(BlurHash), findsNothing);
    expect(
      find.descendant(
        of: find.byType(EventVideoPlayer),
        matching: find.byType(ImageFiltered),
      ),
      findsOneWidget,
    );
  });

  group('a video without a thumbnail', () {
    // A 1x1 PNG, a stand-in for a frame cut from the video.
    final frame = base64Decode(
      'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwAD'
      'hgGAWjR9awAAAABJRU5ErkJggg==',
    );

    Event noThumbnail(String id) => Event(
      content: {
        'msgtype': MessageTypes.Video,
        'body': 'clip.mp4',
        'url': 'mxc://example.org/$id',
        'info': {'mimetype': 'video/mp4', 'size': 2000000},
      },
      type: EventTypes.Message,
      eventId: '\$$id',
      senderId: client.userID!,
      originServerTs: DateTime(2026, 11, 29),
      room: room,
    );

    setUp(() => AppSettings.showThumbnailsInTimeline.setItem(true));
    tearDown(() => AppSettings.showThumbnailsInTimeline.setItem(false));

    testWidgets('keeps the blur until its frame exists, then shows the frame '
        'at the frame\'s own shape', (tester) async {
      final ready = Completer<Uint8List?>();
      var cancelled = false;
      await pumpBubble(
        tester,
        noThumbnail('late'),
        prefetch: (_) => VideoPrefetch(ready.future, () => cancelled = true),
        measurePoster: (_) async => 9 / 16,
      );
      expect(find.byType(BlurHash), findsOneWidget);
      expect(find.byType(Image), findsNothing);
      // No size, thumbnail or bridge data: the generic shape.
      expect(bubbleSize(tester), const Size(280, 157.5));

      ready.complete(frame);
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('poster')), findsOneWidget);
      expect(find.byType(BlurHash), findsNothing);
      // The bubble took the portrait shape the frame has.
      expect(bubbleSize(tester), const Size(180, 320));

      await tester.pumpWidget(const SizedBox());
      expect(cancelled, isTrue);
    });

    testWidgets('a frame the media cache already holds shows at once, at '
        'its shape, with no blur', (tester) async {
      final event = noThumbnail('cached');
      VideoPoster.debugExtract = null;
      MxcImage.prime(
        cacheName: room.id,
        cacheKey: 'poster:${event.eventId}',
        bytes: Uint8List.fromList(frame),
      );
      addTearDown(() => MxcImage.clearCache(room.id));
      await pumpBubble(
        tester,
        event,
        prefetch: (_) => VideoPrefetch(Completer<Uint8List?>().future, () {}),
        measurePoster: (_) async => 9 / 16,
      );
      expect(find.byKey(const ValueKey('poster')), findsOneWidget);
      expect(find.byType(BlurHash), findsNothing);
      expect(bubbleSize(tester), const Size(180, 320));
    });

    testWidgets('a video that has a thumbnail is not asked for a frame', (
      tester,
    ) async {
      var asked = false;
      await pumpBubble(
        tester,
        videoEvent(
          w: 1920,
          h: 1080,
          thumbnailUrl: 'mxc://example.org/thumb',
          thumbnailInfo: {'w': 320, 'h': 180},
        ),
        prefetch: (_) {
          asked = true;
          return VideoPrefetch(Future.value(null), () {});
        },
      );
      // Still claimed, for the download, but nothing replaces its thumbnail.
      expect(asked, isTrue);
      expect(find.byKey(const ValueKey('poster')), findsNothing);
    });
  });

  testWidgets('a video with nothing to show still gets the generic blur', (
    tester,
  ) async {
    await pumpBubble(tester, videoEvent(w: 1920, h: 1080));
    expect(find.byType(BlurHash), findsOneWidget);
  });

  testWidgets('a landscape clip is landscape', (tester) async {
    await pumpBubble(tester, videoEvent(w: 1920, h: 1080));
    expect(bubbleSize(tester), const Size(280, 157.5));
  });

  testWidgets('the centre button plays and pauses the video in place', (
    tester,
  ) async {
    await pumpBubble(tester, videoEvent(w: 1920, h: 1080));

    await tester.tap(find.byTooltip('Play video'));
    await tester.pumpAndSettle();
    expect(loads, 1);
    expect(platform.calls, contains('play'));
    expect(find.byType(ImageViewer), findsNothing);

    // Playing, the button reads as pause, even once it has faded out.
    await tester.pump(const Duration(seconds: 3));
    await tester.tap(find.byTooltip('Pause video'), warnIfMissed: false);
    await tester.pumpAndSettle();
    expect(platform.calls.last, 'pause');
    expect(find.byTooltip('Play video'), findsOneWidget);
    expect(find.byType(ImageViewer), findsNothing);
  });

  testWidgets('the corner button mutes and unmutes', (tester) async {
    await pumpBubble(tester, videoEvent(w: 1920, h: 1080));
    await tester.tap(find.byTooltip('Play video'));
    await tester.pumpAndSettle();
    expect(platform.calls, contains('volume 1.0'));

    await tester.tap(find.byTooltip('Mute'));
    await tester.pump();
    expect(platform.calls.last, 'volume 0.0');
    expect(find.byTooltip('Unmute'), findsOneWidget);

    await tester.tap(find.byTooltip('Unmute'));
    await tester.pump();
    expect(platform.calls.last, 'volume 1.0');
    expect(find.byType(ImageViewer), findsNothing);
  });

  testWidgets('a tap away from the buttons opens the full screen viewer', (
    tester,
  ) async {
    await pumpBubble(tester, videoEvent(w: 1920, h: 1080));
    final box = tester.getRect(bubble());
    await tester.tapAt(box.bottomRight - const Offset(24, 24));
    // The viewer is a page of its own, built on the frame after the push.
    await tester.pump();
    await tester.pump();
    expect(find.byType(ImageViewer), findsOneWidget);
    expect(loads, 0);
    // Let the viewer's download request to the fake server and the
    // database finish in real time.
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 200)),
    );
    await tester.pump(const Duration(milliseconds: 10));
  });

  group('a video that downloads', () {
    late Directory cacheDirectory;

    setUp(() {
      cacheDirectory = Directory.systemTemp.createTempSync('bubble_cache');
      VideoFileCache.debugDirectory = cacheDirectory;
    });

    tearDown(() {
      VideoFileCache.debugDirectory = null;
      cacheDirectory.deleteSync(recursive: true);
    });

    GatedDownloadEvent gatedVideo(String id) => GatedDownloadEvent(
      id: id,
      room: room,
      msgtype: MessageTypes.Video,
      body: 'clip.mp4',
      info: {'w': 1920, 'h': 1080, 'duration': 5000},
    );

    // The real player, which plays through the video cache, and a prefetch
    // that claims nothing, so the test starts the background download.
    Future<void> pumpReal(WidgetTester tester, Event event) async {
      await tester.pumpWidget(
        MaterialApp(
          localizationsDelegates: L10n.localizationsDelegates,
          supportedLocales: L10n.supportedLocales,
          home: Scaffold(
            body: Center(
              child: EventVideoPlayer(
                event,
                playInline: true,
                prefetch: (_) => VideoPrefetch(Future.value(null), () {}),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
    }

    double? ringValue(WidgetTester tester) => tester
        .widget<CircularProgressIndicator>(
          find.byType(CircularProgressIndicator),
        )
        .value;

    testWidgets('pressing play on a video the background is fetching shows '
        'the real progress at once, and an idle video has no ring', (
      tester,
    ) async {
      final event = gatedVideo('joined');
      // What the prefetcher does: fetch with no one listening.
      late Future<File> background;
      await tester.runAsync(() async {
        background = VideoFileCache.fetch(event);
        await event.started();
      });
      await pumpReal(tester, event);
      event.emit(4000);
      await tester.pump();
      // Downloading in the background, nobody has tapped: no ring.
      expect(find.byType(CircularProgressIndicator), findsNothing);
      expect(find.byTooltip('Play video'), findsOneWidget);

      await tester.tap(find.byTooltip('Play video'));
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)),
      );
      await tester.pump();
      expect(ringValue(tester), closeTo(0.4, 0.001));

      event.emit(7000);
      await tester.pump();
      expect(ringValue(tester), closeTo(0.7, 0.001));

      event.finish();
      await tester.runAsync(() async {
        await background;
        await Future<void>.delayed(const Duration(milliseconds: 100));
      });
      await tester.pumpAndSettle();
      expect(event.downloads, 1);
      expect(find.byType(CircularProgressIndicator), findsNothing);
      expect(platform.calls, contains('play'));
    });

    testWidgets('a save from a menu shows its progress on the play '
        'button', (tester) async {
      final event = gatedVideo('saved');
      await pumpReal(tester, event);
      final context = tester.element(find.byType(EventVideoPlayer));
      final saved = event.saveFileWithProgress(context);
      await tester.pump();
      expect(find.byTooltip('Play video'), findsNothing);
      expect(find.byType(Dialog), findsNothing);
      expect(ringValue(tester), 0.0);

      await tester.runAsync(event.started);
      event.emit(2500);
      await tester.pump();
      expect(ringValue(tester), closeTo(0.25, 0.001));

      event.fail(Exception('offline'));
      await tester.runAsync(() => saved);
      await tester.pumpAndSettle();
      expect(find.byTooltip('Play video'), findsOneWidget);
      expect(find.byType(SnackBar), findsOneWidget);
    });
  });

  group('a player that fails', () {
    final codecBusy = PlatformException(
      code: 'VideoError',
      message:
          'Video player had error qc0: MediaCodecVideoRenderer error, '
          'index=0, format=Format(1, null, video/mp4, video/avc, '
          'avc1.640034, 16124627)',
    );

    testWidgets('shows a retry note over the poster, not the bug report '
        'dialog', (tester) async {
      var attempts = 0;
      await pumpBubble(
        tester,
        videoEvent(w: 1920, h: 1080),
        loadController: (event, onProgress) async {
          attempts++;
          if (attempts == 1) throw codecBusy;
          return fakeLoad(event, onProgress);
        },
      );
      await tester.tap(find.byTooltip('Play video'));
      await tester.pumpAndSettle();
      expect(find.textContaining('PlatformException'), findsNothing);
      expect(find.byType(AlertDialog), findsNothing, reason: 'no report');
      expect(find.text("Can't play right now. Tap to retry"), findsOneWidget);

      // Tapping the note tries again, and this time it plays.
      await tester.tap(find.text("Can't play right now. Tap to retry"));
      await tester.pumpAndSettle();
      expect(attempts, 2);
      expect(find.text("Can't play right now. Tap to retry"), findsNothing);
      expect(platform.calls, contains('play'));
    });
  });
}
