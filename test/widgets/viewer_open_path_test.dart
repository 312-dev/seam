// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

// ignore_for_file: depend_on_referenced_packages

import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:fluffychat/config/routes.dart';
import 'package:fluffychat/config/themes.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pages/chat/chat.dart';
import 'package:fluffychat/pages/chat/events/image_bubble.dart';
import 'package:fluffychat/pages/chat/events/video_player.dart' as chat;
import 'package:fluffychat/pages/chat_list/chat_list.dart';
import 'package:fluffychat/pages/image_viewer/desktop_image_viewer_view.dart';
import 'package:fluffychat/pages/image_viewer/image_viewer.dart';
import 'package:fluffychat/pages/image_viewer/image_viewer_view.dart';
import 'package:fluffychat/pages/image_viewer/video_player.dart';
import 'package:fluffychat/pages/media_browser/media_browser_page.dart';
import 'package:fluffychat/pages/media_browser/media_tiles.dart';
import 'package:fluffychat/utils/media_browser/fake_media_browser_source.dart';
import 'package:fluffychat/utils/media_browser/media_browser_source.dart';
import 'package:fluffychat/widgets/avatar.dart';
import 'package:fluffychat/widgets/layouts/two_column_layout.dart';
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
import 'package:video_player/video_player.dart';
import 'package:video_player_platform_interface/video_player_platform_interface.dart';

import '../pages/chat_list/chat_list_fakes.dart';

/// Where to write the film strip of a portrait photo opening; none if empty.
const _out = String.fromEnvironment('OUT');
const _fixtures = 'test/fixtures/pending_media';

class _Client extends FakeChatListClient {
  _Client(super.clientName, {required super.database});

  @override
  bool isLogged() => true;
}

class _Matrix extends FakeMatrix {
  _Matrix(super.fakeClient, super.prefs);

  @override
  bool get isMultiAccount => false;

  @override
  Matrix get widget => Matrix(clients: [fakeClient], store: prefs);
}

/// A message whose file arrives [delay] after it is asked for.
class _Media extends Event {
  final Uint8List bytes;
  final Duration delay;

  /// How often the file itself was asked for.
  int downloads = 0;

  _Media(
    this.bytes,
    this.delay, {
    required super.content,
    required super.eventId,
    required super.originServerTs,
    required super.room,
  }) : super(type: EventTypes.Message, senderId: '@mia:x');

  @override
  Future<MatrixFile> downloadAndDecryptAttachment({
    bool getThumbnail = false,
    Future<Uint8List> Function(Uri)? downloadCallback,
    bool fromLocalStoreOnly = false,
    bool skipScanner = false,
    void Function(int)? onDownloadProgress,
  }) async {
    if (!getThumbnail) downloads++;
    if (delay > Duration.zero) await Future<void>.delayed(delay);
    return MatrixImageFile(bytes: bytes, name: 'a', mimeType: 'image/jpeg');
  }
}

/// A two frame, 48 by 24 GIF.
Uint8List _gif() {
  const frame = [
    // Graphic control: 100 ms, then an image over the whole canvas.
    0x21, 0xF9, 4, 4, 10, 0, 0, 0, //
    0x2C, 0, 0, 0, 0, 48, 0, 24, 0, 0,
  ];
  // LZW at 2 bits with a clear code before every pixel pair keeps the code
  // size at 3 bits: clear, 0, 0, clear, 0, 0, ... end.
  final codes = <int>[
    for (var i = 0; i < 48 * 24 ~/ 2; i++) ...[4, 0, 0],
    5,
  ];
  final packed = <int>[];
  var bits = 0, count = 0;
  for (final code in codes) {
    bits |= code << count;
    count += 3;
    while (count >= 8) {
      packed.add(bits & 255);
      bits >>= 8;
      count -= 8;
    }
  }
  if (count > 0) packed.add(bits & 255);
  final data = <int>[2];
  for (var i = 0; i < packed.length; i += 255) {
    final end = i + 255 < packed.length ? i + 255 : packed.length;
    data
      ..add(end - i)
      ..addAll(packed.sublist(i, end));
  }
  data.add(0);
  return Uint8List.fromList([
    ...'GIF89a'.codeUnits,
    48, 0, 24, 0, 0x81, 0, 0, // 4 colours
    0, 200, 80, 255, 255, 255, 0, 0, 0, 200, 0, 0,
    ...frame, ...data, ...frame, ...data,
    0x3B,
  ]);
}

/// Where a picture was painted in one frame, and the box it flew in or was
/// laid out in.
typedef _Seen = ({
  int ms,
  bool flying,
  double opacity,
  Rect picture,
  Rect box,
  Size? pixels,
});

/// Plays a 16 s landscape clip whose frame is a solid box.
class _Platform extends VideoPlayerPlatform {
  final _events = <int, StreamController<VideoEvent>>{};

  @override
  Future<void> init() async {}

  @override
  Future<int?> createWithOptions(VideoCreationOptions options) async {
    _events[1] = StreamController<VideoEvent>()
      ..add(
        VideoEvent(
          eventType: VideoEventType.initialized,
          size: const Size(1920, 1080),
          duration: const Duration(seconds: 16),
        ),
      );
    return 1;
  }

  @override
  Stream<VideoEvent> videoEventsFor(int playerId) => _events[playerId]!.stream;

  @override
  Future<void> dispose(int playerId) async {}

  @override
  Future<void> setLooping(int playerId, bool looping) async {}

  @override
  Future<void> play(int playerId) async {}

  @override
  Future<void> pause(int playerId) async {}

  @override
  Future<void> setVolume(int playerId, double volume) async {}

  @override
  Future<void> setPlaybackSpeed(int playerId, double speed) async {}

  @override
  Future<void> seekTo(int playerId, Duration position) async {}

  @override
  Future<Duration> getPosition(int playerId) async => Duration.zero;

  @override
  Future<void> setMixWithOthers(bool mixWithOthers) async {}

  @override
  Widget buildViewWithOptions(VideoViewOptions options) =>
      const ColoredBox(color: Color(0xFF00AA55));
}

/// Opening the viewer from the app's own routes. On the desktop, on every
/// frame from the click on, the picture is in the middle of the box it flies
/// in, and in the middle of the window once the flight is over. On a phone a
/// picture shows on every frame, from the bubble's own to where it settles,
/// and it does not move once it has landed.
void main() {
  late _Client client;
  late FakeChatListRoom room;

  setUp(() async {
    client = await setUpFakeChatList<_Client>(
      'viewer open path',
      create: (name, database) => _Client(name, database: database),
    );
    room = addFakeChat(client, '!mia:x', 'Mia Chen', partner: '@mia:x');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    for (final name in ['com.ryanheise.just_audio.methods', 'window_manager']) {
      messenger.setMockMethodCallHandler(
        MethodChannel(name),
        (call) async => call.method == 'isMaximized'
            ? false
            : name == 'window_manager'
            ? null
            : <String, Object?>{},
      );
    }
    messenger.setMockMessageHandler(
      'dev.flutter.pigeon.wakelock_plus_platform_interface.WakelockPlusApi.toggle',
      (_) async => const StandardMessageCodec().encodeMessage(<Object?>[null]),
    );
    ImageViewer.debugDesktopLayout = true;
  });

  tearDown(() {
    ImageViewer.debugDesktopLayout = null;
    MxcImage.clearCache(room.id);
    tearDownFakeChatList(client);
  });

  final boundary = GlobalKey();

  Uint8List file(String name) => File('$_fixtures/$name.jpg').readAsBytesSync();

  _Media media(
    Uint8List bytes,
    int w,
    int h,
    int delay, {
    int i = 0,
    String type = MessageTypes.Image,
    bool thumbnail = false,
    bool sized = true,
  }) => _Media(
    bytes,
    Duration(milliseconds: delay),
    content: {
      'msgtype': type,
      'body': 'a$i',
      'url': 'mxc://x/a$i',
      'info': {
        if (sized) 'w': w,
        if (sized) 'h': h,
        'mimetype': type == MessageTypes.Video ? 'video/mp4' : 'image/jpeg',
        if (thumbnail) 'thumbnail_url': 'mxc://x/t$i',
        if (thumbnail) 'thumbnail_info': {'mimetype': 'image/jpeg'},
      },
    },
    eventId: '\$a$i',
    originServerTs: DateTime(2026, 1, 2, 9, i),
    room: room,
  );

  /// The chat open on [events], in a window [size] physical pixels large.
  Future<void> pumpChat(
    WidgetTester tester,
    List<Event> events, {
    Size size = const Size(1600, 900),
    double zoom = 1,
    Widget? home,
  }) async {
    tester.view.physicalSize = size;
    // The app zoom lays the window out as a higher device pixel ratio does.
    tester.view.devicePixelRatio = zoom;
    addTearDown(tester.view.reset);
    room.setMessages(['Here it is']);
    room.timelineEvents = [...room.timelineEvents!, ...events];
    room.lastEvent = events.last;
    final prefs = await SharedPreferences.getInstance();
    Widget theme(BuildContext context, Widget? child) => Theme(
      data: FluffyThemes.buildTheme(context, Brightness.light),
      child: child!,
    );
    await tester.pumpWidget(
      RepaintBoundary(
        key: boundary,
        child: Provider<MatrixState>.value(
          value: _Matrix(client, prefs),
          child: home != null
              ? MaterialApp(
                  localizationsDelegates: L10n.localizationsDelegates,
                  supportedLocales: L10n.supportedLocales,
                  builder: theme,
                  home: home,
                )
              : MaterialApp.router(
                  debugShowCheckedModeBanner: false,
                  localizationsDelegates: L10n.localizationsDelegates,
                  supportedLocales: L10n.supportedLocales,
                  builder: theme,
                  routerConfig: GoRouter(
                    initialLocation: '/rooms/${Uri.encodeComponent(room.id)}',
                    routes: AppRoutes.routes,
                  ),
                ),
        ),
      ),
    );
    for (var i = 0; i < 12; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 40)),
      );
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  /// The pictures painted over the chat in this frame, other than those in
  /// the viewer's bars, and the video once it plays.
  Iterable<_Seen> seen(int ms) sync* {
    final render = [
      ...find.byType(RawImage).evaluate(),
      ...find
          .descendant(
            of: find.byType(ImageViewer),
            matching: find.byType(VideoPlayer),
          )
          .evaluate(),
    ];
    for (final element in render) {
      final box = element.renderObject! as RenderBox;
      final image = box is RenderImage ? box.image : null;
      if (box is RenderImage && image == null) continue;
      var inViewer = false, skip = false, opacity = 1.0;
      RenderBox? flight;
      element.visitAncestorElements((ancestor) {
        final widget = ancestor.widget;
        if (widget is ViewerFilmstrip ||
            widget is MediaThumbnailStrip ||
            widget is Avatar ||
            widget is ChatPage ||
            widget is MediaBrowserPage ||
            widget is ChatList) {
          skip = true;
        }
        if (widget is FadeTransition) opacity *= widget.opacity.value;
        if (widget is ImageViewer) inViewer = true;
        // The flying hero's Positioned is the outermost one in the overlay.
        if (!inViewer && widget is Positioned) {
          flight = ancestor.renderObject! as RenderBox;
        }
        return true;
      });
      if (skip || opacity == 0) continue;
      var painted = Offset.zero & box.size;
      if (image != null) {
        final fitted = applyBoxFit(
          (box as RenderImage).fit ?? BoxFit.scaleDown,
          Size(image.width.toDouble(), image.height.toDouble()),
          box.size,
        ).destination;
        painted = Alignment.center.inscribe(fitted, painted);
      }
      final view =
          TestWidgetsFlutterBinding.instance.platformDispatcher.implicitView!;
      Rect global(RenderBox box, Rect rect) =>
          MatrixUtils.transformRect(box.getTransformTo(null), rect);
      final middleOf = flight == null
          ? Offset.zero & (view.physicalSize / view.devicePixelRatio)
          : global(flight!, Offset.zero & flight!.size);
      yield (
        ms: ms,
        flying: !inViewer,
        opacity: opacity,
        // What spills over the box it flies in is clipped.
        picture: global(box, painted).intersect(middleOf),
        box: middleOf,
        pixels: image == null
            ? null
            : Size(image.width.toDouble(), image.height.toDouble()),
      );
    }
  }

  /// Clicks [target], or does [act], and records every frame from then on,
  /// 16 ms apart, letting files decode in real time between them.
  Future<List<_Seen>> record(
    WidgetTester tester,
    Finder target, {
    void Function()? act,
    void Function(int ms)? onFrame,
    int frames = 90,
    int holdDecode = 0,
  }) async {
    final all = <_Seen>[];
    if (act != null) {
      act();
    } else {
      // Beside the play button of a video.
      await tester.tapAt(tester.getTopLeft(target) + const Offset(24, 24));
    }
    for (var i = 0; i < frames; i++) {
      await tester.pump(
        i == 0 ? Duration.zero : const Duration(milliseconds: 16),
      );
      all.addAll(seen(i * 16));
      onFrame?.call(i * 16);
      // Held back, images do not decode, as a large one decodes slowly.
      if (i < holdDecode) continue;
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 12)),
      );
    }
    return all;
  }

  void expectCentred(List<_Seen> all, {bool flies = false}) {
    expect(all, isNotEmpty, reason: 'the picture showed');
    expect(all.last.flying, isFalse, reason: 'it landed');
    if (flies) {
      expect(all.any((f) => f.flying), isTrue, reason: 'it flew in');
    }
    final off = [
      for (final f in all)
        if ((f.picture.center - f.box.center).distance > 1)
          (ms: f.ms, flying: f.flying, at: f.picture.center, of: f.box.center),
    ];
    expect(off, isEmpty);
  }

  final bubble = find.byType(ImageBubble);

  /// Loads the app's font and the icons, so a film strip reads as the app.
  Future<void> loadFonts(WidgetTester tester) async {
    await tester.runAsync(() async {
      const fonts = 'assets/fonts/google_sans_flex/GoogleSansFlex';
      final icons =
          '${File(Platform.resolvedExecutable).parent.parent.parent.path}'
          '/material_fonts/MaterialIcons-Regular.otf';
      for (final (family, path) in [
        ('GoogleSansFlex', '$fonts-Regular.ttf'),
        ('Segoe UI', '$fonts-Regular.ttf'),
        ('Roboto', '$fonts-Regular.ttf'),
        ('MaterialIcons', icons),
      ]) {
        final bytes = File(path).readAsBytesSync();
        await (FontLoader(
          family,
        )..addFont(Future.value(ByteData.sublistView(bytes)))).load();
      }
    });
  }

  for (final (name, photo, w, h) in [
    ('portrait', 'dog_on_deck', 576, 1024),
    ('landscape', 'onigiri', 1024, 768),
  ]) {
    for (final delay in [0, 60, 600]) {
      for (final thumbnail in [false, true]) {
        testWidgets('a $name photo whose file takes $delay ms'
            '${thumbnail ? ', with a thumbnail,' : ''} opens centred', (
          tester,
        ) async {
          await pumpChat(tester, [
            media(file(photo), w, h, delay, thumbnail: thumbnail),
          ]);
          expect(find.byType(TwoColumnLayout), findsOneWidget);
          final all = await record(tester, bubble);
          expectCentred(all, flies: delay < 250);
          await finishFakeChatList(tester, client);
        });
      }
    }
  }

  testWidgets('a GIF opens centred', (tester) async {
    await pumpChat(tester, [media(_gif(), 48, 24, 60)]);
    expectCentred(await record(tester, bubble), flies: true);
    await finishFakeChatList(tester, client);
  });

  for (final (name, size, zoom) in [
    ('at 125% app zoom', const Size(1600, 900), 1.25),
    ('in a narrow window', const Size(700, 900), 1.0),
    ('in a light window', const Size(760, 620), 1.0),
    ('in a window of a chat\'s own size', const Size(480, 720), 1.0),
    ('in a wide window', const Size(2560, 1080), 1.0),
  ]) {
    testWidgets('a photo opens centred $name', (tester) async {
      await pumpChat(
        tester,
        [media(file('dog_on_deck'), 576, 1024, 60)],
        size: size,
        zoom: zoom,
      );
      final all = await record(tester, bubble);
      // The viewer's top bar does not fit the smallest of these windows.
      if (size.width < 500) tester.takeException();
      expectCentred(all, flies: true);
      await finishFakeChatList(tester, client);
    });
  }

  for (final sized in [true, false]) {
    testWidgets('a video ${sized ? 'of a known' : 'without a stated'} size '
        'opens centred', (tester) async {
      VideoPlayerPlatform.instance = _Platform();
      EventVideoPlayer.load = (event, onProgress) async {
        await Future<void>.delayed(const Duration(milliseconds: 600));
        final controller = VideoPlayerController.networkUrl(
          Uri.parse('https://x/a.mp4'),
        );
        await controller.initialize();
        return controller;
      };
      addTearDown(() => EventVideoPlayer.load = videoControllerForEvent);
      await pumpChat(tester, [
        media(
          file('dog_on_deck'),
          576,
          1024,
          60,
          type: MessageTypes.Video,
          thumbnail: true,
          sized: sized,
        ),
      ]);
      final all = await record(tester, find.byType(chat.EventVideoPlayer));
      expect(find.byType(VideoPlayer), findsWidgets);
      expectCentred(all, flies: true);
      await finishFakeChatList(tester, client);
    });
  }

  testWidgets('a photo opens centred from the media browser', (tester) async {
    final photo = media(file('onigiri'), 1024, 768, 60);
    final source = _Source(photo);
    await source.loadMore(MediaKind.image);
    await pumpChat(
      tester,
      [photo],
      home: MediaBrowserPage(
        roomId: room.id,
        source: source,
        initialKind: MediaKind.image,
      ),
    );
    expectCentred(await record(tester, find.byType(MediaThumbTile)));
    await finishFakeChatList(tester, client);
    source.dispose();
  });

  for (final count in [5, 60]) {
    testWidgets('the strip of $count opens with the photo shown in its '
        'middle', (tester) async {
      await pumpChat(tester, [
        for (var i = 0; i < count; i++)
          media(file('dog_on_deck'), 576, 1024, 0, i: i),
      ]);
      final row = find.byKey(const ValueKey('viewer-filmstrip'));
      final at = <double>[];
      await record(
        tester,
        bubble.hitTestable().first,
        frames: 40,
        onFrame: (_) {
          if (row.evaluate().isEmpty) return;
          // With few photos the row as a whole is centred.
          final few = find.byKey(const ValueKey('viewer-filmstrip-row'));
          at.add(
            few.evaluate().isNotEmpty
                ? tester.getCenter(few).dx
                : tester
                      .state<ScrollableState>(
                        find.descendant(
                          of: row,
                          matching: find.byType(Scrollable),
                        ),
                      )
                      .position
                      .pixels,
          );
        },
      );
      expect(at, isNotEmpty);
      expect(at.toSet(), hasLength(1), reason: 'it never moves: $at');
      if (count > 5) {
        // The newest photo is at the strip's end.
        expect(at.first, 60 * 60 - 4 + 32 - 1600);
      } else {
        expect(at.first, 800);
      }
      await finishFakeChatList(tester, client);
    });
  }

  testWidgets('a photo in the middle of a long strip is in the window\'s '
      'middle', (tester) async {
    await pumpChat(tester, [
      for (var i = 0; i < 60; i++)
        media(file('dog_on_deck'), 576, 1024, 0, i: i),
    ]);
    unawaited(
      showImageViewer(
        tester.element(bubble.hitTestable().first),
        room.timelineEvents![31],
        timeline: await room.getTimeline(),
      ),
    );
    await tester.pump();
    await tester.pump();
    final current = find.byWidgetPredicate(
      (w) => w is Semantics && (w.properties.selected ?? false),
    );
    expect(
      tester
          .getCenter(
            find.descendant(
              of: find.byType(ViewerFilmstrip),
              matching: current,
            ),
          )
          .dx,
      moreOrLessEquals(800, epsilon: 1),
    );
    await finishFakeChatList(tester, client);
  });

  for (final delay in [0, 60, 180, 300]) {
    testWidgets('a photo whose file takes $delay ms is fetched once and does '
        'not blink as it lands', (tester) async {
      final photo = media(file('dog_on_deck'), 576, 1024, delay);
      await pumpChat(tester, [photo]);
      photo.downloads = 0;
      final all = await record(tester, bubble);
      expectCentred(all, flies: delay < 200);
      // One frame after another from the first it shows in, never fainter.
      for (var i = 1; i < all.length; i++) {
        expect(all[i].ms - all[i - 1].ms, 16, reason: 'shown throughout');
        expect(
          all[i].opacity,
          greaterThanOrEqualTo(all[i - 1].opacity - 0.001),
          reason: 'at ${all[i].ms} ms',
        );
      }
      expect(photo.downloads, 1);
      expect(all.first.ms, lessThan(delay + 100));
      await finishFakeChatList(tester, client);
    });
  }

  for (final (name, w, h) in [
    ('portrait', 576, 1024),
    ('landscape', 1024, 768),
    ('small GIF', 48, 24),
    ('zoomed', 576, 1024),
    ('paged to', 1024, 768),
  ]) {
    testWidgets('a $name photo shrinks back into its bubble', (tester) async {
      final paged = name == 'paged to';
      final bytes = w == 48 ? _gif() : file(w < h ? 'dog_on_deck' : 'onigiri');
      await pumpChat(tester, [
        media(bytes, w, h, 0),
        if (paged) media(file('dog_on_deck'), 576, 1024, 0, i: 1),
      ]);
      // The newest is the first in the list.
      final to = tester.getRect(paged ? bubble.last : bubble);
      await record(tester, bubble.first, frames: 60);
      if (paged) {
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
        await record(tester, bubble, act: () {}, frames: 60);
      }
      if (name == 'zoomed') {
        await tester.sendKeyEvent(LogicalKeyboardKey.equal);
        await record(tester, bubble, act: () {}, frames: 30);
      }
      final viewer = tester.element(find.byType(ImageViewer));
      final all = await record(
        tester,
        bubble,
        act: Navigator.of(viewer).pop,
        frames: 30,
      );
      final from = all.first.picture;
      expect(all.first.flying, isFalse);
      final flight = all.where((f) => f.flying).toList();
      expect(flight, isNotEmpty);
      // It fills the box it flies in, which leads from where it was shown
      // to its bubble.
      for (final f in flight) {
        expect(
          (f.picture.center - f.box.center).distance,
          lessThan(1),
          reason: '${f.ms} ms: $f',
        );
        // Fitted: the box's tween does not keep the picture's shape exactly.
        expect(
          (f.picture.width - f.box.width).abs() < 2 ||
              (f.picture.height - f.box.height).abs() < 2,
          isTrue,
          reason: '${f.ms} ms: $f',
        );
      }
      expect((flight.first.picture.center - from.center).distance, lessThan(8));
      expect(flight.first.picture.width, closeTo(from.width, 12));
      expect((flight.last.picture.center - to.center).distance, lessThan(4));
      expect(flight.last.picture.width, closeTo(to.width, 4));
      await finishFakeChatList(tester, client);
    });
  }

  group('on a phone', () {
    // A Pixel's screen: 1080 by 2400 pixels at 2.625.
    const phone = Size(1080, 2400);
    const ratio = 2.625;
    final screen = Offset.zero & phone / ratio;

    setUp(() => ImageViewer.debugDesktopLayout = false);

    /// Where a picture of [natural] size settles: in the middle of the
    /// screen, scaled down to fit it.
    Rect settled(Size natural) => Alignment.center.inscribe(
      applyBoxFit(BoxFit.scaleDown, natural, screen.size).destination,
      screen,
    );

    /// The visible spinners squeezed into a sliver, as a spinner laid out in
    /// a box with no width is.
    int squashedSpinners() => [
      for (final element in find.byType(CircularProgressIndicator).evaluate())
        if (element.renderObject case final RenderBox box
            when box.hasSize && box.size.width < 4 && box.size.height > 4)
          box,
    ].length;

    /// The largest picture of [frame] at full opacity.
    _Seen? shown(Iterable<_Seen> frame) {
      _Seen? best;
      for (final f in frame) {
        if (f.opacity < 0.99 || f.picture.shortestSide < 20) continue;
        if (best == null || f.picture.width > best.picture.width) best = f;
      }
      return best;
    }

    /// The pixel size of the largest picture drawn under [finder].
    Size pixelsUnder(WidgetTester tester, Finder finder) => tester
        .widgetList<RawImage>(
          find.descendant(of: finder, matching: find.byType(RawImage)),
        )
        .map((raw) => raw.image)
        .nonNulls
        .map((i) => Size(i.width.toDouble(), i.height.toDouble()))
        .reduce((a, b) => a.width > b.width ? a : b);

    /// Checks an opening, from the click to the end: a picture at full
    /// opacity on every frame, the bubble's own picture on the first one,
    /// and once landed the picture where it settles on every frame.
    void expectOpening(
      List<_Seen> all, {
      required Size bubblePixels,
      required Rect landed,
      required int squashed,
    }) {
      final frames = <int, List<_Seen>>{};
      for (final f in all) {
        (frames[f.ms] ??= []).add(f);
      }
      final problems = <String>[];
      for (var ms = 16; ms <= all.last.ms; ms += 16) {
        final frame = frames[ms] ?? const <_Seen>[];
        final best = shown(frame);
        if (best == null) {
          problems.add('$ms ms: nothing shown');
          continue;
        }
        if (ms == 16 && !frame.any((f) => f.pixels == bubblePixels)) {
          problems.add('16 ms: not the bubble\'s picture');
        }
        if (!best.flying &&
            ((best.picture.center - landed.center).distance > 1.5 ||
                (best.picture.width - landed.width).abs() > 1.5)) {
          problems.add('$ms ms: at ${best.picture}, settles at $landed');
        }
      }
      expect(all.last.flying, isFalse, reason: 'it landed');
      expect(problems, isEmpty);
      expect(squashed, 0, reason: 'no spinner squeezed into a sliver');
    }

    /// Checks a closing: a picture at full opacity on every frame of the
    /// flight, which starts where the picture was and ends on the bubble.
    void expectClosing(
      List<_Seen> all, {
      required Rect from,
      required Rect to,
    }) {
      final flight = <int, _Seen>{};
      for (final f in all.where((f) => f.flying)) {
        final best = shown([f, ?flight[f.ms]]);
        if (best != null) flight[f.ms] = best;
      }
      expect(flight, isNotEmpty);
      final ends = flight.keys.reduce((a, b) => a > b ? a : b);
      final problems = [
        for (var ms = 16; ms <= ends; ms += 16)
          if (flight[ms] == null) '$ms ms: nothing shown',
      ];
      expect(problems, isEmpty);
      final first = flight[16]!.picture;
      expect((first.center - from.center).distance, lessThan(12));
      expect(first.width, closeTo(from.width, 16));
      final last = flight[ends]!.picture;
      expect((last.center - to.center).distance, lessThan(4));
      expect(last.width, closeTo(to.width, 4));
    }

    for (final (name, photo, w, h, hold, sized) in [
      ('portrait photo', 'dog_on_deck', 576, 1024, 0, true),
      ('photo that decodes slowly', 'dog_on_deck', 576, 1024, 50, true),
      ('photo of no stated size', 'dog_on_deck', 576, 1024, 0, false),
      ('landscape photo', 'onigiri', 1024, 768, 0, true),
      ('GIF', '', 48, 24, 0, true),
    ]) {
      testWidgets('a $name opens from its bubble without a gap or a jump, '
          'and closes back into it', (tester) async {
        await pumpChat(
          tester,
          [media(photo.isEmpty ? _gif() : file(photo), w, h, 60, sized: sized)],
          size: phone,
          zoom: ratio,
        );
        final from = tester.getRect(bubble);
        final bubblePixels = pixelsUnder(tester, bubble);
        var squashed = 0;
        final opening = await record(
          tester,
          bubble,
          holdDecode: hold,
          onFrame: (_) => squashed += squashedSpinners(),
        );
        final landed = settled(Size(w.toDouble(), h.toDouble()));
        expectOpening(
          opening,
          bubblePixels: bubblePixels,
          landed: landed,
          squashed: squashed,
        );
        final viewer = tester.element(find.byType(ImageViewer));
        final closing = await record(
          tester,
          bubble,
          act: Navigator.of(viewer).pop,
          frames: 30,
        );
        expectClosing(closing, from: landed, to: from);
        await finishFakeChatList(tester, client);
      });
    }

    testWidgets('a video flies from its bubble\'s poster', (tester) async {
      VideoPlayerPlatform.instance = _Platform();
      EventVideoPlayer.load = (event, onProgress) async {
        await Future<void>.delayed(const Duration(milliseconds: 600));
        final controller = VideoPlayerController.networkUrl(
          Uri.parse('https://x/a.mp4'),
        );
        await controller.initialize();
        return controller;
      };
      addTearDown(() => EventVideoPlayer.load = videoControllerForEvent);
      await pumpChat(
        tester,
        [
          media(
            file('dog_on_deck'),
            576,
            1024,
            60,
            type: MessageTypes.Video,
            thumbnail: true,
          ),
        ],
        size: phone,
        zoom: ratio,
      );
      final target = find.byType(chat.EventVideoPlayer);
      final poster = pixelsUnder(tester, target);
      final all = await record(tester, target, frames: 40);
      final flying = {
        for (final f in all)
          if (f.flying) f.ms,
      };
      expect(flying, isNotEmpty);
      final without = {
        for (final ms in flying)
          if (!all.any((f) => f.ms == ms && f.flying && f.pixels == poster)) ms,
      };
      expect(without, isEmpty, reason: 'the bubble\'s poster flies');
      await finishFakeChatList(tester, client);
    });

    testWidgets('phone film strip', skip: _out.isEmpty, (tester) async {
      await loadFonts(tester);
      await pumpChat(
        tester,
        [media(file('dog_on_deck'), 576, 1024, 60)],
        size: phone,
        zoom: ratio,
      );
      await tester.tapAt(tester.getTopLeft(bubble) + const Offset(24, 24));
      for (var i = 0; i < 70; i++) {
        await tester.pump(
          i == 0 ? Duration.zero : const Duration(milliseconds: 16),
        );
        // Held back, as a large photo decodes slowly on a phone.
        if (i >= 50) {
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 12)),
          );
        }
        if (![3, 10, 20, 35, 60].contains(i)) continue;
        await tester.runAsync(() async {
          final image =
              await (boundary.currentContext!.findRenderObject()!
                      as RenderRepaintBoundary)
                  .toImage(pixelRatio: 0.5);
          final png = await image.toByteData(format: ui.ImageByteFormat.png);
          File('$_out/phone_${'${i * 16}'.padLeft(4, '0')}.png')
            ..parent.createSync(recursive: true)
            ..writeAsBytesSync(png!.buffer.asUint8List());
        });
      }
      await finishFakeChatList(tester, client);
    });
  });

  testWidgets('film strip', skip: _out.isEmpty, (tester) async {
    await loadFonts(tester);
    await pumpChat(tester, [media(file('dog_on_deck'), 576, 1024, 0)]);
    await tester.tap(bubble);
    for (var i = 0; i < 60; i++) {
      await tester.pump(
        i == 0 ? Duration.zero : const Duration(milliseconds: 16),
      );
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 12)),
      );
      if (![5, 8, 12, 15, 45].contains(i)) continue;
      await tester.runAsync(() async {
        final image =
            await (boundary.currentContext!.findRenderObject()!
                    as RenderRepaintBoundary)
                .toImage(pixelRatio: 0.5);
        final png = await image.toByteData(format: ui.ImageByteFormat.png);
        File('$_out/${'${i * 16}'.padLeft(4, '0')}.png')
          ..parent.createSync(recursive: true)
          ..writeAsBytesSync(png!.buffer.asUint8List());
      });
    }
    await finishFakeChatList(tester, client);
  });
}

/// A media browser over [photo] alone.
class _Source extends FakeMediaBrowserSource {
  final Event photo;

  _Source(this.photo)
    : super({
        MediaKind.image: [
          MediaItem(
            eventId: photo.eventId,
            roomId: photo.room.id,
            kind: MediaKind.image,
            sentAt: photo.originServerTs,
            senderId: photo.senderId,
            mxc: null,
          ),
        ],
      });

  @override
  Event? eventFor(MediaItem item) => photo;
}
