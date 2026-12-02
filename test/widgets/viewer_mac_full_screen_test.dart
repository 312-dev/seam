// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

// ignore_for_file: implementation_imports

import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pages/image_viewer/image_viewer.dart';
import 'package:fluffychat/utils/mac_full_screen.dart';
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

/// The desktop viewer's full screen on macOS: the window's own full screen
/// (macos/Runner/FullScreenChannel.swift), whose state the runner reports
/// back however it changes.
void main() {
  const channel = MethodChannel('chat.fluffy.fluffychat/full_screen');
  late FakeChatListClient client;
  late FakeChatListRoom room;
  late List<String> calls;
  late bool windowFullScreen;

  setUp(() async {
    PlatformInfos.debugOperatingSystem = 'macos';
    client = await setUpFakeChatList('viewer mac full screen');
    room = addFakeChat(client, '!mia:x', 'Mia', partner: '@mia:x');
    calls = [];
    windowFullScreen = false;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          calls.add('${call.method} ${call.arguments ?? ''}'.trim());
          return call.method == 'isOn' ? windowFullScreen : null;
        });
  });

  tearDown(() {
    PlatformInfos.debugOperatingSystem = null;
    ImageViewer.debugDesktopLayout = null;
    MacFullScreen.debugReset();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
    tearDownFakeChatList(client);
  });

  /// What the runner sends when the window has entered or left full screen.
  Future<void> windowChanged(WidgetTester tester, bool on) async {
    windowFullScreen = on;
    await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
      channel.name,
      const StandardMethodCodec().encodeMethodCall(MethodCall('changed', on)),
      (_) {},
    );
    await tester.pump();
  }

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

  Future<void> chooseFromMore(WidgetTester tester, String label) async {
    await tester.tap(find.byTooltip('More'));
    await settle(tester);
    await tester.tap(find.text(label));
    await settle(tester);
  }

  testWidgets('More offers full screen, which the window enters; the menu '
      'then offers to leave it', (tester) async {
    await open(tester);
    await chooseFromMore(tester, 'Full screen');
    expect(calls, ['isOn', 'set true']);

    await windowChanged(tester, true);
    await tester.tap(find.byTooltip('More'));
    await settle(tester);
    expect(find.text('Exit full screen'), findsOneWidget);
    await tester.tapAt(Offset.zero);
    await settle(tester);
    await finishFakeChatList(tester, client);
  });

  testWidgets('Escape in full screen leaves it and keeps the viewer; a '
      'second Escape closes the viewer', (tester) async {
    await open(tester);
    await chooseFromMore(tester, 'Full screen');
    await windowChanged(tester, true);

    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await settle(tester);
    expect(calls.last, 'set false');
    expect(find.byType(ImageViewer), findsOneWidget);

    await windowChanged(tester, false);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await settle(tester);
    expect(find.byType(ImageViewer), findsNothing);
    expect(calls.where((c) => c.startsWith('set')), ['set true', 'set false']);
    await finishFakeChatList(tester, client);
  });

  testWidgets('closing the viewer leaves the full screen it entered', (
    tester,
  ) async {
    await open(tester);
    await chooseFromMore(tester, 'Full screen');
    await windowChanged(tester, true);
    await tester.tap(find.byTooltip('Close'));
    await settle(tester);
    expect(find.byType(ImageViewer), findsNothing);
    expect(calls.last, 'set false');
    await finishFakeChatList(tester, client);
  });

  testWidgets('a window already in full screen stays so when the viewer '
      'closes', (tester) async {
    windowFullScreen = true;
    await open(tester);
    await tester.tap(find.byTooltip('More'));
    await settle(tester);
    expect(find.text('Exit full screen'), findsOneWidget);
    await tester.tapAt(Offset.zero);
    await settle(tester);

    await tester.tap(find.byTooltip('Close'));
    await settle(tester);
    expect(find.byType(ImageViewer), findsNothing);
    expect(calls, ['isOn']);
    await finishFakeChatList(tester, client);
  });

  testWidgets('leaving full screen with the window button is followed, and '
      'closing then changes nothing', (tester) async {
    await open(tester);
    await chooseFromMore(tester, 'Full screen');
    await windowChanged(tester, true);
    await windowChanged(tester, false);
    await tester.tap(find.byTooltip('More'));
    await settle(tester);
    expect(find.text('Full screen'), findsOneWidget);
    await tester.tapAt(Offset.zero);
    await settle(tester);

    await tester.tap(find.byTooltip('Close'));
    await settle(tester);
    expect(calls.where((c) => c.startsWith('set')), ['set true']);
    await finishFakeChatList(tester, client);
  });
}
