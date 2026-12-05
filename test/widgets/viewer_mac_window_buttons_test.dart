// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

// ignore_for_file: implementation_imports

import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pages/image_viewer/image_viewer.dart';
import 'package:fluffychat/utils/mac_window_chrome.dart';
import 'package:fluffychat/utils/platform_infos.dart';
import 'package:fluffychat/utils/windows_shell.dart';
import 'package:fluffychat/widgets/matrix.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:matrix/matrix.dart';
import 'package:matrix/src/models/timeline_chunk.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../pages/chat_list/chat_list_fakes.dart';

/// The desktop viewer on macOS leaves the window's buttons and its moving to
/// AppKit: the Windows ones it draws (`WindowButtons`, `WindowMoveArea`) call
/// window_manager, which the Mac app never initializes, and its first call
/// there ends the app. The buttons AppKit draws float over the viewer's top
/// left corner, so its bar starts below them.
void main() {
  late FakeChatListClient client;
  late FakeChatListRoom room;

  setUp(() async {
    PlatformInfos.debugOperatingSystem = 'macos';
    client = await setUpFakeChatList('viewer mac window buttons');
    room = addFakeChat(client, '!mia:x', 'Mia', partner: '@mia:x');
  });

  tearDown(() {
    PlatformInfos.debugOperatingSystem = null;
    ImageViewer.debugDesktopLayout = null;
    MacWindowChrome.debugReset();
    tearDownFakeChatList(client);
  });

  Event photo(int i) => Event(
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

  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 4; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 30)),
      );
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  Future<void> open(WidgetTester tester) async {
    ImageViewer.debugDesktopLayout = true;
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final prefs = await SharedPreferences.getInstance();
    final events = [photo(2), photo(1)];
    final timeline = Timeline(
      room: room,
      chunk: TimelineChunk(events: events),
    );
    await tester.pumpWidget(
      Provider<MatrixState>.value(
        value: FakeMatrix(client, prefs),
        child: MaterialApp(
          builder: (context, child) => MacTitleBarInset(child: child!),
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
    await settle(tester);
    await tester.tap(find.text('open'));
    await settle(tester);
  }

  testWidgets('draws no window buttons or move area of its own', (
    tester,
  ) async {
    await open(tester);
    expect(find.byType(ImageViewer), findsOneWidget);
    expect(find.byType(WindowButtons), findsNothing);
    expect(find.byType(WindowMoveArea), findsNothing);
    await finishFakeChatList(tester, client);
  });

  testWidgets('its bar starts below the window buttons', (tester) async {
    MacWindowChrome.titleBarHeight.value = 32;
    await open(tester);
    expect(tester.getTopLeft(find.byTooltip('Close')).dy, greaterThan(32));
    await finishFakeChatList(tester, client);
  });

  testWidgets('in full screen its bar is at the top of the window', (
    tester,
  ) async {
    // No band: the window buttons slide away in full screen.
    await open(tester);
    expect(tester.getTopLeft(find.byTooltip('Close')).dy, lessThan(32));
    await finishFakeChatList(tester, client);
  });

  testWidgets('on Windows it still draws them', (tester) async {
    PlatformInfos.debugOperatingSystem = 'windows';
    await open(tester);
    expect(find.byType(WindowButtons), findsOneWidget);
    expect(find.byType(WindowMoveArea), findsOneWidget);
    await finishFakeChatList(tester, client);
  });
}
