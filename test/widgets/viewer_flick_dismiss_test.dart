// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

// ignore_for_file: implementation_imports, depend_on_referenced_packages

import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pages/image_viewer/image_viewer.dart';
import 'package:fluffychat/utils/platform_infos.dart';
import 'package:fluffychat/widgets/matrix.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:matrix/matrix.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../pages/chat_list/chat_list_fakes.dart';

/// A flick down on a picture closes the viewer and nothing under it: on a
/// phone the app's pages sit in a shell route on the root navigator, which
/// the viewer is pushed on, so a second pop there takes the shell and every
/// page in it, and the router is left with nothing to show.
void main() {
  late FakeChatListClient client;
  late FakeChatListRoom room;

  setUpAll(() => ImageViewer.debugDesktopLayout = false);
  tearDownAll(() => ImageViewer.debugDesktopLayout = null);

  setUp(() async {
    client = await setUpFakeChatList('viewer flick dismiss');
    room = addFakeChat(client, '!family:x', 'Family', partner: '@mia:x');
  });

  tearDown(() => tearDownFakeChatList(client));

  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 4; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 30)),
      );
      await tester.pump(const Duration(milliseconds: 150));
    }
  }

  Event picture() => Event(
    content: {
      'msgtype': MessageTypes.Image,
      'body': 'IMG_1.jpg',
      'url': 'mxc://x/picture1',
      'info': {'w': 400, 'h': 300, 'mimetype': 'image/jpeg'},
    },
    type: EventTypes.Message,
    eventId: '\$picture1',
    senderId: '@mia:x',
    originServerTs: DateTime(2026, 12, 5, 8, 40),
    room: room,
  );

  testWidgets('a fast flick down closes only the viewer, over the media '
      'browser in a shell route', (tester) async {
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 2.625;
    addTearDown(tester.view.reset);
    // The viewer as a phone runs it; the fake client is set up as the
    // test's host.
    PlatformInfos.debugOperatingSystem = 'android';
    addTearDown(() => PlatformInfos.debugOperatingSystem = null);
    final prefs = await SharedPreferences.getInstance();
    final event = picture();
    final router = GoRouter(
      initialLocation: '/rooms/details',
      routes: [
        ShellRoute(
          builder: (context, state, child) => child,
          routes: [
            GoRoute(
              path: '/rooms',
              builder: (context, state) =>
                  const Scaffold(body: Text('chat list')),
              routes: [
                GoRoute(
                  path: 'details',
                  builder: (context, state) =>
                      const Scaffold(body: Text('chat details')),
                  routes: [
                    GoRoute(
                      path: 'media',
                      builder: (context, state) => Scaffold(
                        body: Builder(
                          builder: (context) => Center(
                            child: TextButton(
                              onPressed: () => showImageViewer(context, event),
                              child: const Text('media browser'),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ],
        ),
      ],
    );
    addTearDown(router.dispose);
    await tester.pumpWidget(
      Provider<MatrixState>.value(
        value: FakeMatrix(client, prefs),
        child: MaterialApp.router(
          routerConfig: router,
          localizationsDelegates: L10n.localizationsDelegates,
          supportedLocales: L10n.supportedLocales,
        ),
      ),
    );
    await settle(tester);
    // As the chat details open the media browser.
    router.push('/rooms/details/media');
    await settle(tester);
    await tester.tap(find.text('media browser'));
    await settle(tester);
    expect(find.byType(ImageViewer), findsOneWidget);

    // A flick well past the viewer's dismiss speed.
    await tester.flingFrom(
      tester.getCenter(find.byType(ImageViewer)),
      const Offset(0, 400),
      4000,
    );
    await settle(tester);

    expect(tester.takeException(), isNull);
    expect(find.byType(ImageViewer), findsNothing);
    expect(
      find.text('media browser'),
      findsOneWidget,
      reason: 'the page the viewer was opened from shows again',
    );
    expect(
      router.routerDelegate.currentConfiguration.isNotEmpty,
      isTrue,
      reason: 'the router still has pages to show',
    );
  });
}
