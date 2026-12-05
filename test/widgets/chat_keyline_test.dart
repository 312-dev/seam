// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

// ignore_for_file: depend_on_referenced_packages

import 'dart:io';
import 'dart:ui' as ui;

import 'package:fluffychat/config/themes.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pages/chat/chat.dart';
import 'package:fluffychat/pages/chat/chat_app_bar_title.dart';
import 'package:fluffychat/pages/chat/events/message.dart';
import 'package:fluffychat/utils/platform_infos.dart';
import 'package:fluffychat/widgets/avatar.dart';
import 'package:fluffychat/widgets/matrix.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/rendering.dart';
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

/// The timeline lines up with the chat's header: its leftmost bubble or
/// sender avatar starts where the header's back arrow is drawn (or its
/// title, where there is no back button), and the user's bubbles end where
/// the menu's three dots do. Checked on the pixels the header draws, on an
/// Android phone, an iPhone (whose back arrow is another glyph) and in a
/// wide desktop window, one-to-one and in a group.
void main() {
  late FakeChatListClient client;
  var run = 0;

  setUpAll(() async {
    final icons = File(
      '${File(Platform.resolvedExecutable).parent.parent.parent.path}'
      '/material_fonts/MaterialIcons-Regular.otf',
    );
    await (FontLoader(
          'MaterialIcons',
        )..addFont(Future.value(ByteData.sublistView(icons.readAsBytesSync()))))
        .load();
  });

  setUp(() async {
    client = await setUpFakeChatList('chat keyline');
    run++;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMessageHandler(
          'dev.flutter.pigeon.wakelock_plus_platform_interface.WakelockPlusApi.toggle',
          (_) async =>
              const StandardMessageCodec().encodeMessage(<Object?>[null]),
        );
  });

  tearDown(() {
    PlatformInfos.debugOperatingSystem = null;
    tearDownFakeChatList(client);
  });

  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 6; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)),
      );
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  const shot = ValueKey('shot');
  const scale = 4.0;

  Future<(Uint8List, int)> pixels(WidgetTester tester) async =>
      (await tester.runAsync(() async {
        final boundary = tester.renderObject<RenderRepaintBoundary>(
          find.byKey(shot),
        );
        final image = await boundary.toImage(pixelRatio: scale);
        final data = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
        final width = image.width;
        image.dispose();
        return (data!.buffer.asUint8List(), width);
      }))!;

  /// The drawn left and right edges of the icon [icon] in the header: the
  /// pixels of its box that differ from the bar behind it.
  (double, double) inkOf(
    WidgetTester tester,
    (Uint8List, int) shotPixels,
    IconData icon,
  ) {
    final (rgba, width) = shotPixels;
    final box = tester.getRect(
      find
          .descendant(of: find.byType(AppBar), matching: find.byIcon(icon))
          .first,
    );
    int at(int x, int y, int c) => rgba[(y * width + x) * 4 + c];
    final y0 = (box.top * scale).round(), y1 = (box.bottom * scale).round();
    final x0 = (box.left * scale).round(), x1 = (box.right * scale).round();
    // The bar just above the icon, inside its button, which draws nothing
    // there at rest.
    final bx = (box.center.dx * scale).round();
    final by = ((box.top - 3) * scale).round();
    var left = x1, right = x0;
    for (var y = y0; y < y1; y++) {
      for (var x = x0; x < x1; x++) {
        var d = 0;
        for (var c = 0; c < 3; c++) {
          final diff = (at(x, y, c) - at(bx, by, c)).abs();
          if (diff > d) d = diff;
        }
        if (d < 64) continue;
        if (x < left) left = x;
        if (x + 1 > right) right = x + 1;
      }
    }
    return (left / scale, right / scale);
  }

  /// The box of the bubble around [text].
  Rect bubbleOf(WidgetTester tester, String text) => tester.getRect(
    find
        .ancestor(
          of: find.text(text, findRichText: true),
          matching: find.byWidgetPredicate(
            (w) =>
                w is Container &&
                w.decoration is BoxDecoration &&
                (w.decoration! as BoxDecoration).borderRadius is BorderRadius &&
                w.clipBehavior == Clip.antiAlias,
          ),
        )
        .first,
  );

  for (final (window, size, dpr, platform) in [
    ('phone', const Size(412, 915), 2.625, TargetPlatform.android),
    ('iPhone', const Size(393, 852), 3.0, TargetPlatform.iOS),
    (
      'wide desktop window',
      const Size(1600, 1000),
      1.0,
      TargetPlatform.windows,
    ),
  ]) {
    for (final group in [false, true]) {
      testWidgets('$window, ${group ? 'group' : 'one-to-one'}', (tester) async {
        tester.view.physicalSize = size * dpr;
        tester.view.devicePixelRatio = dpr;
        addTearDown(tester.view.reset);
        debugDefaultTargetPlatformOverride = platform;
        PlatformInfos.debugOperatingSystem = platform.name;
        final room = group
            ? addFakeChat(client, '!grp$run:x', 'Squad Goals')
            : addFakeChat(client, '!dm$run:x', 'Sam', partner: '@sam:x');
        for (final (user, name) in [('@sam:x', 'Sam'), ('@me:x', 'Me')]) {
          room.setState(
            StrippedStateEvent(
              type: EventTypes.RoomMember,
              content: {'membership': 'join', 'displayname': name},
              senderId: user,
              stateKey: user,
            ),
          );
        }
        room.setMessages(['From Sam', 'From me'], partner: '@sam:x');
        final prefs = await SharedPreferences.getInstance();
        final router = GoRouter(
          routes: [
            GoRoute(path: '/', builder: (_, _) => const SizedBox()),
            GoRoute(
              path: '/chat',
              builder: (_, _) => ChatPage(roomId: room.id),
            ),
          ],
        );
        await tester.pumpWidget(
          RepaintBoundary(
            key: shot,
            child: Provider<MatrixState>.value(
              value: _Matrix(client, prefs),
              child: MaterialApp.router(
                // The banner would cover the menu's dots.
                debugShowCheckedModeBanner: false,
                localizationsDelegates: L10n.localizationsDelegates,
                supportedLocales: L10n.supportedLocales,
                routerConfig: router,
                builder: (context, child) => Theme(
                  data: FluffyThemes.buildTheme(context, Brightness.dark),
                  child: child!,
                ),
              ),
            ),
          ),
        );
        // Opened from somewhere, so a phone shows its back button.
        router.push('/chat');
        await settle(tester);

        final shotPixels = await pixels(tester);
        final hasBack = find
            .descendant(
              of: find.byType(AppBar),
              matching: find.byType(BackButton),
            )
            .evaluate()
            .isNotEmpty;
        final headerLeft = hasBack
            ? inkOf(
                tester,
                shotPixels,
                platform == TargetPlatform.iOS
                    ? Icons.arrow_back_ios_new_rounded
                    : Icons.arrow_back,
              ).$1
            : tester.getRect(find.byType(ChatHeaderAvatar)).left;
        final headerRight = inkOf(
          tester,
          shotPixels,
          platform == TargetPlatform.iOS ? Icons.more_horiz : Icons.more_vert,
        ).$2;

        final timelineLeft = group
            ? tester
                  .getRect(
                    find
                        .descendant(
                          of: find.byType(Message),
                          matching: find.byType(Avatar),
                        )
                        .first,
                  )
                  .left
            : bubbleOf(tester, 'From Sam').left;
        final timelineRight = bubbleOf(tester, 'From me').right;
        expect(timelineLeft, moreOrLessEquals(headerLeft, epsilon: 1));
        expect(timelineRight, moreOrLessEquals(headerRight, epsilon: 1));

        await tester.pumpWidget(const SizedBox());
        await tester.pump(const Duration(seconds: 11));
        debugDefaultTargetPlatformOverride = null;
      });
    }
  }
}
