// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

// ignore_for_file: depend_on_referenced_packages

// Renders the chat list's width handle as built, with the real chat list,
// chat page, settings pages and theme, light and dark, to
// build/chat_list_resize_built/<theme>_<frame>.png:
//
//   2_hover        the main window, 1300x820, a mouse over the edge
//   3_min          dragged to the narrowest, held
//   4_max          dragged to the widest, held
//   5_released     460 kept from before
//   6_tablet       an Android tablet in column mode, 1024x768: the handle
//                  always shows
//   7_settings     settings at the same width
//
// Where the mockup's frame of the same name is in build/chat_list_resize
// (rendered from the mockup at d1ac1a9a9), compare_<theme>_<frame>.png
// puts it on the left and the built frame on the right.
//
//   flutter test test/mockups/chat_list_resize_built_test.dart

import 'dart:io';
import 'dart:ui' as ui;

import 'package:fluffychat/config/setting_keys.dart';
import 'package:fluffychat/config/themes.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pages/chat/chat.dart';
import 'package:fluffychat/pages/chat_list/chat_list.dart';
import 'package:fluffychat/pages/settings/settings.dart';
import 'package:fluffychat/pages/settings_chat/settings_chat.dart';
import 'package:fluffychat/utils/android_spell_check.dart';
import 'package:fluffychat/utils/platform_infos.dart';
import 'package:fluffychat/widgets/layouts/two_column_layout.dart';
import 'package:fluffychat/widgets/matrix.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:image/image.dart' as img;
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../pages/chat_list/chat_list_fakes.dart';
import '../pages/settings/settings_fakes.dart';

const _out = 'build/chat_list_resize_built';
const _mockups = 'build/chat_list_resize';
const _seed = Color(0xFF1A5AD7);
const _shortcuts = MethodChannel('im.fluffychat.flutter_shortcuts_new');

class _Matrix extends FakeMatrix {
  _Matrix(super.fakeClient, super.prefs);

  @override
  bool get isMultiAccount => false;
}

/// What the pointer does to the handle before the frame is taken.
enum _Pointer { none, hover, dragToMin, dragToMax }

enum _Frame {
  hover('2_hover', Size(1300, 820), 380, _Pointer.hover),
  narrowest('3_min', Size(1300, 820), 380, _Pointer.dragToMin),
  widest('4_max', Size(1300, 820), 380, _Pointer.dragToMax),
  released('5_released', Size(1300, 820), 460, _Pointer.none),
  tablet('6_tablet', Size(1024, 768), 460, _Pointer.none, os: 'android'),
  settings('7_settings', Size(1300, 820), 460, _Pointer.none);

  final String file;
  final Size size;

  /// The width kept from before.
  final double stored;
  final _Pointer pointer;
  final String os;

  const _Frame(
    this.file,
    this.size,
    this.stored,
    this.pointer, {
    this.os = 'windows',
  });
}

void main() {
  late FakeSettingsClient client;

  setUpAll(() async {
    final loader = FontLoader('GoogleSansFlex');
    for (final weight in ['Regular', 'Medium', 'SemiBold', 'Bold']) {
      final file = File(
        'assets/fonts/google_sans_flex/GoogleSansFlex-$weight.ttf',
      );
      loader.addFont(
        Future.value(ByteData.sublistView(file.readAsBytesSync())),
      );
    }
    await loader.load();
    final icons = File(
      '${File(Platform.resolvedExecutable).parent.parent.parent.path}'
      '/material_fonts/MaterialIcons-Regular.otf',
    );
    expect(icons.existsSync(), isTrue, reason: icons.path);
    await (FontLoader(
          'MaterialIcons',
        )..addFont(Future.value(ByteData.sublistView(icons.readAsBytesSync()))))
        .load();
  });

  setUp(() async {
    client = await setUpFakeSettings('chat list resize');
    final now = DateTime.now();
    final drew = addFakeChat(
      client,
      '!drew:x',
      'Drew Andersen',
      partner: '@imessage_drew:x',
      lastMessageTime: now,
    );
    addFakeBridge(drew);
    drew.setMessages(
      [
        'Are we still on for Saturday?',
        'Yes! Kizuki on Clark at 7',
        'Perfect, I will book it',
        'Bring the umbrella, it is pouring',
        'Ha, will do',
      ],
      partner: '@imessage_drew:x',
      end: now,
    );
    for (final (id, name, minutes, preview) in [
      ('!mia:x', 'Mia Chen', 4, 'Can you send me the photos from Saturday'),
      ('!squad:x', 'Squad Goals', 9, 'Who is in for Sunday brunch?'),
      ('!jordan:x', 'Jordan Lee', 30, 'Running 10 late, save me a seat'),
      ('!sam:x', 'Sam Rivera', 75, 'Thanks for coming last night!'),
      ('!run:x', 'Saturday Morning Run Club', 190, 'Route for this week'),
    ]) {
      final room = addFakeChat(
        client,
        id,
        name,
        partner: '@imessage_${name.split(' ').first.toLowerCase()}:x',
        lastMessageTime: now.subtract(Duration(minutes: minutes)),
      );
      addFakeBridge(room);
      room.setMessages(
        [preview],
        partner: '@imessage_${name.split(' ').first.toLowerCase()}:x',
        end: now.subtract(Duration(minutes: minutes)),
      );
    }
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
      ..setMockMessageHandler(
        'dev.flutter.pigeon.wakelock_plus_platform_interface.WakelockPlusApi.toggle',
        (_) async =>
            const StandardMessageCodec().encodeMessage(<Object?>[null]),
      )
      ..setMockMethodCallHandler(
        const MethodChannel(AndroidSpellCheckService.channelName),
        (_) async => const <Object?>[],
      )
      ..setMockMethodCallHandler(_shortcuts, (_) async => null);
  });

  tearDown(() async {
    PlatformInfos.debugOperatingSystem = null;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
      ..setMockMethodCallHandler(
        const MethodChannel(AndroidSpellCheckService.channelName),
        null,
      )
      ..setMockMethodCallHandler(_shortcuts, null);
    await AppSettings.store.remove(AppSettings.chatListWidth.key);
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

  for (final brightness in Brightness.values) {
    for (final frame in _Frame.values) {
      testWidgets(
        '${brightness.name} ${frame.file}',
        (tester) async {
          const dpr = 2.0;
          tester.view.physicalSize = frame.size * dpr;
          tester.view.devicePixelRatio = dpr;
          addTearDown(tester.view.reset);
          debugDisableShadows = false;
          PlatformInfos.debugOperatingSystem = frame.os;
          await AppSettings.chatListWidth.setItem(frame.stored);
          final prefs = await SharedPreferences.getInstance();
          final router = GoRouter(
            initialLocation: frame == _Frame.settings
                ? '/rooms/settings/chat'
                : '/rooms/!drew:x',
            routes: [
              GoRoute(
                path: '/rooms',
                builder: (_, _) => const ChatList(activeChat: null),
                routes: [
                  GoRoute(
                    path: 'settings/chat',
                    builder: (_, _) => const TwoColumnLayout(
                      mainView: Settings(),
                      sideView: SettingsChat(),
                      hasNavigationRail: false,
                    ),
                  ),
                  GoRoute(
                    path: ':roomid',
                    builder: (_, state) => TwoColumnLayout(
                      mainView: ChatList(
                        activeChat: state.pathParameters['roomid'],
                        displayNavigationRail: true,
                      ),
                      sideView: ChatPage(
                        roomId: state.pathParameters['roomid']!,
                      ),
                    ),
                  ),
                ],
              ),
            ],
          );
          await tester.pumpWidget(
            RepaintBoundary(
              key: const ValueKey('shot'),
              child: Provider<MatrixState>.value(
                value: _Matrix(client, prefs),
                child: MaterialApp.router(
                  debugShowCheckedModeBanner: false,
                  localizationsDelegates: L10n.localizationsDelegates,
                  supportedLocales: L10n.supportedLocales,
                  routerConfig: router,
                  builder: (context, child) => Theme(
                    data: FluffyThemes.buildTheme(context, brightness, _seed),
                    child: child!,
                  ),
                ),
              ),
            ),
          );
          await settle(tester);
          await settle(tester);

          final handle = find.byKey(const ValueKey('chat-list-width-handle'));
          TestGesture? held;
          switch (frame.pointer) {
            case _Pointer.none:
              break;
            case _Pointer.hover:
              held = await tester.createGesture(kind: PointerDeviceKind.mouse);
              await held.addPointer(location: tester.getCenter(handle));
            case _Pointer.dragToMin || _Pointer.dragToMax:
              held = await tester.startGesture(
                tester.getCenter(handle),
                kind: PointerDeviceKind.mouse,
              );
              final dx = frame.pointer == _Pointer.dragToMin ? -200.0 : 300.0;
              for (var i = 1; i <= 10; i++) {
                await held.moveBy(Offset(dx / 10, 0));
                await tester.pump(const Duration(milliseconds: 16));
              }
          }
          await settle(tester);

          final boundary = tester.renderObject<RenderRepaintBoundary>(
            find.byKey(const ValueKey('shot')),
          );
          final name = '${brightness.name}_${frame.file}';
          await tester.runAsync(() async {
            final image = await boundary.toImage(pixelRatio: dpr);
            final bytes = await image.toByteData(
              format: ui.ImageByteFormat.png,
            );
            image.dispose();
            final built = bytes!.buffer.asUint8List();
            File('$_out/$name.png')
              ..createSync(recursive: true)
              ..writeAsBytesSync(built);
            final mockup = File('$_mockups/$name.png');
            if (!mockup.existsSync()) return;
            final left = img.decodePng(mockup.readAsBytesSync())!;
            final right = img.decodePng(built)!;
            const gap = 40;
            final sheet = img.Image(
              width: left.width + right.width + 3 * gap,
              height: left.height + 2 * gap,
            );
            img.fill(sheet, color: img.ColorRgb8(18, 18, 20));
            img.compositeImage(sheet, left, dstX: gap, dstY: gap);
            img.compositeImage(
              sheet,
              right,
              dstX: left.width + 2 * gap,
              dstY: gap,
            );
            File(
              '$_out/compare_$name.png',
            ).writeAsBytesSync(img.encodePng(sheet));
          });
          if (frame.pointer == _Pointer.hover) {
            await held!.removePointer();
          } else {
            await held?.up();
          }
          await tester.pumpWidget(const SizedBox());
          await tester.pump(const Duration(seconds: 11));
          debugDisableShadows = true;
        },
        variant: TargetPlatformVariant.only(
          frame.os == 'android'
              ? TargetPlatform.android
              : TargetPlatform.windows,
        ),
      );
    }
  }
}
