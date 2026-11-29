// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

// ignore_for_file: implementation_imports

import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pages/image_viewer/image_viewer.dart';
import 'package:fluffychat/pages/image_viewer/image_viewer_view.dart';
import 'package:fluffychat/widgets/matrix.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:matrix/matrix.dart';
import 'package:matrix/src/models/timeline_chunk.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../pages/chat_list/chat_list_fakes.dart';

/// Where the pointer is for every zoom: up and right of the middle, so a
/// zoom about the middle shows.
const _cursor = Offset(980, 260);

void main() {
  late FakeChatListClient client;
  late FakeChatListRoom room;

  setUp(() async {
    client = await setUpFakeChatList('viewer trackpad zoom');
    room = addFakeChat(client, '!mia:x', 'Mia', partner: '@mia:x');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('window_manager'),
          (call) async => call.method == 'isMaximized' ? false : null,
        );
  });

  tearDown(() {
    ImageViewer.debugDesktopLayout = null;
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

  /// The desktop viewer in a 1280x800 window, on the middle of three
  /// pictures.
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
    await tester.tap(find.text('open'));
    await frames(tester, 30);
  }

  Future<void> finish(WidgetTester tester) =>
      finishFakeChatList(tester, client);

  ZoomableMediaState zoom(WidgetTester tester) => tester.state(
    find.byType(ZoomableMedia).hitTestable(at: Alignment.center),
  );

  /// Where [scene], a point of the picture, is drawn now, in the zoom's own
  /// coordinates.
  Offset drawnAt(WidgetTester tester, Offset scene) =>
      MatrixUtils.transformPoint(zoom(tester).transform.value, scene);

  Offset local(WidgetTester tester, Offset global) => tester
      .renderObject<RenderBox>(
        find.byType(ZoomableMedia).hitTestable(at: Alignment.center),
      )
      .globalToLocal(global);

  /// Runs [gesture] and checks the picture zoomed in around [_cursor]: the
  /// point of the picture under the cursor is still under it.
  Future<void> expectZoomAroundCursor(
    WidgetTester tester,
    Future<void> Function() gesture, {
    double tolerance = 2,
  }) async {
    final cursor = local(tester, _cursor);
    final scene = zoom(tester).transform.toScene(cursor);
    await gesture();
    await frames(tester, 30);
    expect(
      zoom(tester).transform.value.getMaxScaleOnAxis(),
      greaterThan(1.3),
      reason: 'zoomed in',
    );
    final drift = drawnAt(tester, scene) - cursor;
    expect(drift.distance, lessThan(tolerance), reason: 'drifted by $drift');
  }

  /// A touchpad pinch at [_cursor] up to [to], as Windows reports one.
  /// DirectManipulation describes the gesture as a transform of the content
  /// zoomed about the cursor, so each update carries, besides the scale,
  /// that zoom's translation, (1 - scale) times the cursor's position, as
  /// its pan. The fingers themselves do not move.
  Future<void> trackpadPinch(WidgetTester tester, {double to = 2}) async {
    final pad = await tester.createGesture(kind: PointerDeviceKind.trackpad);
    await pad.panZoomStart(_cursor);
    await tester.pump(const Duration(milliseconds: 16));
    for (var i = 1; i <= 10; i++) {
      final scale = 1 + (to - 1) * i / 10;
      await pad.panZoomUpdate(
        _cursor,
        scale: scale,
        pan: _cursor * (1 - scale),
      );
      await tester.pump(const Duration(milliseconds: 16));
    }
    await pad.panZoomEnd();
  }

  testWidgets('a touchpad pinch zooms around the cursor', (tester) async {
    await open(tester);
    await expectZoomAroundCursor(tester, () => trackpadPinch(tester));
    await finish(tester);
  });

  testWidgets('a touchpad pinch follows the touchpad\'s scale', (tester) async {
    await open(tester);
    await trackpadPinch(tester, to: 1.8);
    await frames(tester, 30);
    expect(
      zoom(tester).transform.value.getMaxScaleOnAxis(),
      closeTo(1.8, 0.05),
    );
    await finish(tester);
  });

  testWidgets('a two finger touchpad pan moves a zoomed picture', (
    tester,
  ) async {
    await open(tester);
    await trackpadPinch(tester);
    await frames(tester, 30);
    final cursor = local(tester, _cursor);
    final scene = zoom(tester).transform.toScene(cursor);
    final pad = await tester.createGesture(kind: PointerDeviceKind.trackpad);
    await pad.panZoomStart(_cursor);
    await tester.pump(const Duration(milliseconds: 16));
    for (var i = 1; i <= 10; i++) {
      await pad.panZoomUpdate(_cursor, pan: Offset(-6.0 * i, 0));
      await tester.pump(const Duration(milliseconds: 16));
    }
    await pad.panZoomEnd();
    await frames(tester, 60);
    final moved = drawnAt(tester, scene) - cursor;
    expect(moved.dx, lessThan(-40), reason: 'moved by $moved');
    expect(moved.dy.abs(), lessThan(2));
    await finish(tester);
  });

  testWidgets('Ctrl+scroll zooms around the cursor', (tester) async {
    await open(tester);
    await expectZoomAroundCursor(tester, () async {
      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      for (var i = 0; i < 3; i++) {
        tester.binding.handlePointerEvent(
          const PointerScrollEvent(
            kind: PointerDeviceKind.mouse,
            position: _cursor,
            scrollDelta: Offset(0, -120),
          ),
        );
        await tester.pump(const Duration(milliseconds: 16));
      }
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    });
    await finish(tester);
  });

  testWidgets('a touchscreen pinch zooms around the fingers', (tester) async {
    await open(tester);
    // A test moves one finger at a time, so the pinch can start from a
    // midpoint half a step off, which the zoom scales up to a few pixels.
    await expectZoomAroundCursor(tolerance: 8, tester, () async {
      final a = await tester.startGesture(_cursor - const Offset(30, 0));
      final b = await tester.startGesture(_cursor + const Offset(30, 0));
      for (var i = 0; i < 10; i++) {
        await a.moveBy(const Offset(-6, 0));
        await b.moveBy(const Offset(6, 0));
        await tester.pump(const Duration(milliseconds: 16));
      }
      await a.up();
      await b.up();
    });
    await finish(tester);
  });
}
