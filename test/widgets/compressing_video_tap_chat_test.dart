// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

// ignore_for_file: depend_on_referenced_packages

import 'dart:async';
import 'dart:ui' as ui;

import 'package:fluffychat/config/themes.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pages/chat/chat.dart';
import 'package:fluffychat/pages/chat/events/media_sending_indicator.dart';
import 'package:fluffychat/pages/chat/events/video_player.dart';
import 'package:fluffychat/pages/image_viewer/image_viewer.dart';
import 'package:fluffychat/utils/local_media_preview.dart';
import 'package:fluffychat/utils/media_send_progress.dart';
import 'package:fluffychat/widgets/matrix.dart';
import 'package:fluffychat/widgets/mxc_image.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:matrix/matrix.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../pages/chat_list/chat_list_fakes.dart';

class _Matrix extends FakeMatrix {
  _Matrix(super.fakeClient, super.prefs);

  @override
  bool get isMultiAccount => false;
}

Future<Uint8List> _png() async {
  final recorder = ui.PictureRecorder();
  ui.Canvas(recorder).drawRect(
    const ui.Rect.fromLTWH(0, 0, 9, 16),
    ui.Paint()..color = const ui.Color(0xFF1E88E5),
  );
  final image = await recorder.endRecording().toImage(9, 16);
  final data = await image.toByteData(format: ui.ImageByteFormat.png);
  return data!.buffer.asUint8List();
}

/// Lets the chat's async work and animations finish.
Future<void> settle(WidgetTester tester) async {
  for (var i = 0; i < 8; i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 50)),
    );
    await tester.pump(const Duration(milliseconds: 100));
  }
}

void main() {
  late FakeChatListClient client;
  late FakeChatListRoom room;

  setUp(() async {
    client = await setUpFakeChatList('compress tap');
    room = addFakeChat(client, '!self:x', 'Gray Adams', partner: '@gray:x');
    // The chat's sounds and the viewer's video have no plugins here.
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('com.ryanheise.just_audio.methods'),
          (_) async => <String, Object?>{},
        );
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMessageHandler(
          'dev.flutter.pigeon.wakelock_plus_platform_interface.WakelockPlusApi.toggle',
          (_) async =>
              const StandardMessageCodec().encodeMessage(<Object?>[null]),
        );
  });

  tearDown(() {
    MxcImage.clearCache(room.id);
    tearDownFakeChatList(client);
  });

  const txid = 'txn-video';

  /// The chat with a video this device is compressing, as `prepareMediaForRoom`
  /// shows it: a sending message under [txid] with its poster primed and a
  /// ring at 23%.
  Future<void> pumpCompressingChat(
    WidgetTester tester, {
    bool first = true,
    EventStatus status = EventStatus.sending,
  }) async {
    ImageViewer.debugDesktopLayout = false;
    addTearDown(() => ImageViewer.debugDesktopLayout = null);
    final poster = (await tester.runAsync(_png))!;
    final video = MatrixVideoFile(
      bytes: Uint8List(8),
      name: 'PXL.mp4',
      mimeType: 'video/mp4',
      width: 1080,
      height: 1920,
      duration: 8000,
    );
    await tester.pumpWidget(const SizedBox());
    if (first) {
      primeLocalMediaPreview(
        room: room,
        txid: txid,
        file: video,
        thumbnail: MatrixImageFile(bytes: poster, name: 'poster.png'),
      );
      MediaSendProgress.begin(txid);
      MediaSendProgress.update(txid, 0.23);
      addTearDown(() => MediaSendProgress.finish(txid));
    }
    tester.view.physicalSize = const Size(412 * 2, 760 * 2);
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);
    room.setMessages(['Here is the video']);
    final echo = Event(
      content: {
        'msgtype': video.msgType,
        'body': video.name,
        'filename': video.name,
        'info': video.info,
      },
      type: EventTypes.Message,
      eventId: txid,
      senderId: '@me:x',
      originServerTs: DateTime.now(),
      status: status,
      unsigned: {'transaction_id': txid},
      room: room,
    );
    room.timelineEvents = [...room.timelineEvents!, echo];
    room.lastEvent = echo;
    final prefs = await SharedPreferences.getInstance();
    final router = GoRouter(
      initialLocation: '/chat',
      routes: [
        GoRoute(
          path: '/chat',
          builder: (_, _) => ChatPage(roomId: room.id),
        ),
      ],
    );
    await tester.pumpWidget(
      Provider<MatrixState>.value(
        value: _Matrix(client, prefs),
        child: MaterialApp.router(
          debugShowCheckedModeBanner: false,
          localizationsDelegates: L10n.localizationsDelegates,
          supportedLocales: L10n.supportedLocales,
          routerConfig: router,
          builder: (context, child) => Theme(
            data: FluffyThemes.buildTheme(context, Brightness.light),
            child: child!,
          ),
        ),
      ),
    );
    await settle(tester);
  }

  void expectPosterAndRing(double percent) {
    expect(find.byType(EventVideoPlayer), findsOneWidget);
    expect(find.text('${(percent * 100).round()}%'), findsOneWidget);
    expect(
      find.descendant(
        of: find.byType(EventVideoPlayer),
        matching: find.byType(MxcImage),
      ),
      findsOneWidget,
      reason: 'the poster shows',
    );
  }

  testWidgets('a tap on a compressing video opens nothing', (tester) async {
    await pumpCompressingChat(tester);
    expectPosterAndRing(0.23);
    await tester.tapAt(tester.getCenter(find.byType(EventVideoPlayer)));
    await settle(tester);
    expect(find.byType(ImageViewer), findsNothing);
    expectPosterAndRing(0.23);
  });

  testWidgets('opening and closing the viewer on a compressing video keeps '
      'its poster and ring', (tester) async {
    await pumpCompressingChat(tester);
    final context = tester.element(find.byType(EventVideoPlayer));
    final event = tester
        .widget<EventVideoPlayer>(find.byType(EventVideoPlayer))
        .event;
    unawaited(showImageViewer(context, event));
    await settle(tester);
    expect(find.byType(ImageViewer), findsOneWidget);
    // The viewer tries to load the video, which has nothing to download
    // while it compresses, and reports that in a dialog above itself. Closing
    // everything above the chat closes both.
    Navigator.of(
      tester.element(find.byType(ImageViewer)),
    ).popUntil((route) => route.isFirst);
    await settle(tester);
    expect(find.byType(ImageViewer), findsNothing);
    expectPosterAndRing(0.23);
    MediaSendProgress.update(txid, 0.5);
    await tester.pump();
    expect(find.text('50%'), findsOneWidget, reason: 'the ring keeps updating');
  });

  testWidgets('leaving the chat and coming back keeps the poster, the ring '
      'and its progress until the video is sent', (tester) async {
    await pumpCompressingChat(tester);
    expectPosterAndRing(0.23);

    // Back to the chat list: the chat page is disposed, which empties its
    // room's image cache.
    await tester.pumpWidget(const SizedBox());
    await settle(tester);
    MediaSendProgress.update(txid, 0.6);

    await pumpCompressingChat(tester, first: false);
    expectPosterAndRing(0.6);
    MediaSendProgress.update(txid, 0.9);
    await tester.pump();
    expect(find.text('90%'), findsOneWidget, reason: 'progress advances');

    // The encode ends while the chat is away: the upload ring takes over.
    await tester.pumpWidget(const SizedBox());
    await settle(tester);
    MediaSendProgress.finish(txid);
    await pumpCompressingChat(tester, first: false);
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('Compressing'), findsNothing);
    expect(find.byType(MediaSendingIndicator), findsOneWidget);
    expect(
      find.descendant(
        of: find.byType(EventVideoPlayer),
        matching: find.byType(MxcImage),
      ),
      findsOneWidget,
      reason: 'the poster shows under the upload ring',
    );
    expect(MxcImage.isPinned(room.id, txid), isTrue, reason: 'still sending');

    // Sent: the preview is let go but the bubble keeps drawing it.
    await pumpCompressingChat(tester, first: false, status: EventStatus.synced);
    expect(find.byType(MediaSendingIndicator), findsNothing);
    expect(MxcImage.isPinned(room.id, txid), isFalse, reason: 'released');
    expect(
      find.descendant(
        of: find.byType(EventVideoPlayer),
        matching: find.byType(MxcImage),
      ),
      findsOneWidget,
    );
  });
}
