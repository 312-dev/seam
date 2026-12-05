// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

// ignore_for_file: implementation_imports

import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pages/image_viewer/image_viewer.dart';
import 'package:fluffychat/utils/linux_title_bar.dart';
import 'package:fluffychat/utils/platform_infos.dart';
import 'package:fluffychat/widgets/matrix.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:matrix/matrix.dart';
import 'package:matrix/src/models/timeline_chunk.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../pages/chat_list/chat_list_fakes.dart';

/// The desktop viewer's top bar holds up to eleven controls in one row. A
/// chat window opens 480 points wide and narrows to 320, so the bar gives
/// its actions to the More menu, and then the zoom and the count away, as
/// the window narrows. On Linux the bar holds GNOME's window buttons, at
/// the end or the start as the desktop's layout puts them.
void main() {
  late FakeChatListClient client;
  late FakeChatListRoom room;

  setUp(() async {
    client = await setUpFakeChatList('viewer narrow bar');
    room = addFakeChat(client, '!mia:x', 'Mia', partner: '@mia:x');
  });

  tearDown(() {
    LinuxTitleBar.debugDrawn = null;
    LinuxTitleBar.settings.value = const LinuxTitleBarSettings();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(const MethodChannel('window_manager'), null);
    PlatformInfos.debugOperatingSystem = null;
    ImageViewer.debugDesktopLayout = null;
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

  /// Opens the viewer with every action it can have, in a window [width]
  /// wide; on Linux with the app drawing the title bar, its buttons where
  /// [layout] (a `gtk-decoration-layout`) puts them.
  Future<void> open(
    WidgetTester tester,
    String os,
    double width, {
    String? layout,
  }) async {
    PlatformInfos.debugOperatingSystem = os;
    if (layout != null) {
      LinuxTitleBar.debugDrawn = true;
      LinuxTitleBar.settings.value = LinuxTitleBarSettings(
        layout: WindowControlLayout.parse(layout),
      );
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(
            const MethodChannel('window_manager'),
            (call) async => switch (call.method) {
              'isMaximized' || 'isFullScreen' => false,
              _ => null,
            },
          );
    }
    ImageViewer.debugDesktopLayout = true;
    tester.view.physicalSize = Size(width, 720);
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
                        onReply: (_) {},
                        onShowInChat: (_) {},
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
    expect(find.byType(ImageViewer), findsOneWidget);
  }

  for (final (os, layout) in [
    ('macos', null),
    ('windows', null),
    // Ubuntu's buttons, at the end, and the same three at the start.
    ('linux', ':minimize,maximize,close'),
    ('linux', 'close,minimize,maximize:'),
  ]) {
    final on = layout == null ? os : '$os "$layout"';
    for (var width = 320.0; width <= 920; width += 20) {
      testWidgets('the bar fits a $width wide window on $on', (tester) async {
        await open(tester, os, width, layout: layout);
        expect(tester.takeException(), isNull);
        expect(find.byTooltip('Close'), findsOneWidget);
        await finishFakeChatList(tester, client);
      });
    }

    testWidgets('a wide window on $on has its actions in the bar', (
      tester,
    ) async {
      await open(tester, os, 1280, layout: layout);
      expect(find.byTooltip('Forward'), findsOneWidget);
      expect(find.byTooltip('Download file'), findsOneWidget);
      expect(find.text('Fit'), findsOneWidget);
      await finishFakeChatList(tester, client);
    });

    testWidgets('a chat window on $on has them in the More menu', (
      tester,
    ) async {
      await open(tester, os, 480, layout: layout);
      expect(find.byTooltip('Forward'), findsNothing);
      await tester.tap(find.byTooltip('More'));
      await settle(tester);
      expect(find.text('Forward'), findsOneWidget);
      expect(find.text('Download file'), findsOneWidget);
      // Full screen is for Windows and macOS only (ImageViewer.canFullScreen).
      expect(
        find.text('Full screen'),
        os == 'linux' ? findsNothing : findsOneWidget,
      );
      await finishFakeChatList(tester, client);
    });
  }
}
