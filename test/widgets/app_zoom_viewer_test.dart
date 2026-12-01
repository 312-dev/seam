// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

// ignore_for_file: implementation_imports

import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pages/image_viewer/image_viewer.dart';
import 'package:fluffychat/pages/image_viewer/image_viewer_view.dart';
import 'package:fluffychat/utils/app_zoom/app_zoom_controller.dart';
import 'package:fluffychat/widgets/app_zoom_scope.dart';
import 'package:fluffychat/widgets/matrix.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:matrix/matrix.dart';
import 'package:matrix/src/models/timeline_chunk.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../pages/chat_list/chat_list_fakes.dart';

/// Ctrl and plus while the photo viewer is open belong to the photo.
void main() {
  late FakeChatListClient client;
  late FakeChatListRoom room;
  late AppZoomController zoom;

  setUp(() async {
    client = await setUpFakeChatList('app zoom viewer');
    room = addFakeChat(client, '!mia:x', 'Mia', partner: '@mia:x');
    zoom = AppZoomController(enabled: true);
    AppZoomController.instance = zoom;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('window_manager'),
          (call) async => call.method == 'isMaximized' ? false : null,
        );
  });

  tearDown(() {
    ImageViewer.debugDesktopLayout = null;
    AppZoomController.instance = AppZoomController(enabled: false);
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(const MethodChannel('window_manager'), null);
    tearDownFakeChatList(client);
  });

  Event picture(int i) => Event(
    content: {
      'msgtype': MessageTypes.Image,
      'body': 'm$i',
      'url': 'mxc://x/m$i',
      'info': {'w': 4000, 'h': 3000, 'mimetype': 'image/jpeg'},
    },
    type: EventTypes.Message,
    eventId: '\$m$i',
    senderId: '@mia:x',
    originServerTs: DateTime(2026, 11, 27, 9, i),
    room: room,
  );

  Future<void> frames(WidgetTester tester, int count) async {
    for (var i = 0; i < count; i++) {
      await tester.pump(const Duration(milliseconds: 16));
    }
  }

  Future<void> open(WidgetTester tester) async {
    ImageViewer.debugDesktopLayout = true;
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final prefs = await SharedPreferences.getInstance();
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
          builder: (context, app) =>
              AppZoomScope(controller: zoom, child: app!),
          home: Builder(
            builder: (context) => Scaffold(
              body: Center(
                child: TextButton(
                  onPressed: () =>
                      showImageViewer(context, events[1], timeline: timeline),
                  child: const Text('open'),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    for (var i = 0; i < 4; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 30)),
      );
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  Future<void> ctrl(WidgetTester tester, LogicalKeyboardKey key) async {
    await tester.sendKeyDownEvent(LogicalKeyboardKey.control);
    await tester.sendKeyEvent(key);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.control);
    await frames(tester, 30);
  }

  ZoomableMediaState photo(WidgetTester tester) => tester.state(
    find.byType(ZoomableMedia).hitTestable(at: Alignment.center),
  );

  testWidgets('the app zooms outside the viewer', (tester) async {
    await open(tester);
    await ctrl(tester, LogicalKeyboardKey.equal);
    expect(zoom.percent, 110);
    await tester.pump(
      AppZoomScope.chipDuration + const Duration(milliseconds: 1),
    );
    await finishFakeChatList(tester, client);
  });

  testWidgets('Ctrl and plus zoom the photo, not the app, while it is open', (
    tester,
  ) async {
    await open(tester);
    await tester.tap(find.text('open'));
    await frames(tester, 30);
    expect(zoom.suppressed, isTrue);
    expect(photo(tester).transform.value.getMaxScaleOnAxis(), 1.0);

    await ctrl(tester, LogicalKeyboardKey.equal);
    expect(zoom.changes, 0, reason: 'the app did not zoom');
    expect(
      photo(tester).transform.value.getMaxScaleOnAxis(),
      greaterThan(1.0),
      reason: 'the photo did',
    );
    await finishFakeChatList(tester, client);
  });

  testWidgets('closing the viewer gives the keys back', (tester) async {
    await open(tester);
    await tester.tap(find.text('open'));
    await frames(tester, 30);
    expect(zoom.suppressed, isTrue);

    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await frames(tester, 60);
    expect(zoom.suppressed, isFalse);
    await ctrl(tester, LogicalKeyboardKey.equal);
    expect(zoom.percent, 110);
    await tester.pump(
      AppZoomScope.chipDuration + const Duration(milliseconds: 1),
    );
    await finishFakeChatList(tester, client);
  });
}
