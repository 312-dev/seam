// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

// ignore_for_file: depend_on_referenced_packages

// Renders the composer's emoji picker as built, opened from the emoji
// button, light and dark, to build/emoji_popover_built/<theme>_<frame>.png:
//
//   2_popover       Windows main window, 1300x820: the popover
//   3_window_480    a chat window at its default 480x720
//   3b_window_320   a chat window at its minimum width, 320: the clamp
//   4_stickers      as 2 in a chat with stickers
//   5_phone         an Android phone, 412x915, a chat with stickers: the
//                   panel in the keyboard's place
//
// Where the mockup's frame of the same name is in build/emoji_popover
// (rendered from the mockup at 93109f694), compare_<theme>_<frame>.png
// puts it on the left and the built frame on the right.
//
// The emoji are drawn in the host's own colour emoji font (Segoe UI Emoji
// on Windows, Apple Color Emoji on macOS, Noto Color Emoji on Linux), as
// the app draws them there. On a host with none of these the frames are
// skipped, as they would show empty boxes for the emoji.
//
//   flutter test test/mockups/emoji_popover_built_test.dart

import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:fluffychat/config/setting_keys.dart';
import 'package:fluffychat/config/themes.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pages/chat/chat.dart';
import 'package:fluffychat/pages/chat_list/chat_list.dart';
import 'package:fluffychat/utils/android_spell_check.dart';
import 'package:fluffychat/utils/platform_infos.dart';
import 'package:fluffychat/widgets/layouts/two_column_layout.dart';
import 'package:fluffychat/widgets/matrix.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:image/image.dart' as img;
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../pages/chat_list/chat_list_fakes.dart';

const _out = 'build/emoji_popover_built';
const _mockups = 'build/emoji_popover';
const _seed = Color(0xFF1A5AD7);
const _shortcuts = MethodChannel('im.fluffychat.flutter_shortcuts_new');

const _recents = [
  '😂', '❤️', '👍', '😭', '🙏', '😊', '🔥', '😍', '🎉', '🥰', //
  '😅', '👀', '🤣', '✨', '💀', '😘', '🙌', '😁', '👏', '💯', //
  '🤔', '😎', '🥺', '😢', '😆', '😉', '🤗', '💙',
];

/// The host's colour emoji font, by the family name emoji_picker_flutter
/// asks for (its DefaultEmojiTextStyle), or null on a host without one.
final (String, File)? _emojiFont = [
  ('Segoe UI Emoji', File(r'C:\Windows\Fonts\seguiemj.ttf')),
  ('Apple Color Emoji', File('/System/Library/Fonts/Apple Color Emoji.ttc')),
  (
    'Noto Color Emoji',
    File('/usr/share/fonts/truetype/noto/NotoColorEmoji.ttf'),
  ),
].where((font) => font.$2.existsSync()).firstOrNull;

/// What the theme falls back to for emoji in the rest of the app's text.
const _emojiFallback = 'HostEmoji';

class _Matrix extends FakeMatrix {
  _Matrix(super.fakeClient, super.prefs);

  @override
  bool get isMultiAccount => false;
}

enum _Frame {
  wide('2_popover', Size(1300, 820), 'windows', twoColumn: true),
  window480('3_window_480', Size(480, 720), 'windows'),
  window320('3b_window_320', Size(320, 720), 'windows'),
  withStickers(
    '4_stickers',
    Size(1300, 820),
    'windows',
    twoColumn: true,
    stickers: true,
  ),
  onPhone('5_phone', Size(412, 915), 'android', stickers: true);

  final String file;
  final Size size;
  final String os;
  final bool twoColumn;
  final bool stickers;

  const _Frame(
    this.file,
    this.size,
    this.os, {
    this.twoColumn = false,
    this.stickers = false,
  });
}

void main() {
  late FakeChatListClient client;
  late FakeChatListRoom drew;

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
    final emoji = _emojiFont;
    if (emoji == null) return;
    // Under the name the theme's fallback uses, and under the one the
    // emoji picker asks for.
    for (final family in [_emojiFallback, emoji.$1]) {
      await (FontLoader(family)..addFont(
            Future.value(ByteData.sublistView(emoji.$2.readAsBytesSync())),
          ))
          .load();
    }
  });

  setUp(() async {
    client = await setUpFakeChatList('emoji popover built');
    final now = DateTime.now();
    drew = addFakeChat(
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
    for (final (id, name, minutes) in [
      ('!mia:x', 'Mia Chen', 4),
      ('!squad:x', 'Squad Goals', 9),
      ('!jordan:x', 'Jordan Lee', 30),
      ('!sam:x', 'Sam Rivera', 75),
    ]) {
      addFakeChat(
        client,
        id,
        name,
        partner: '@imessage_${name.split(' ').first.toLowerCase()}:x',
        lastMessageTime: now.subtract(Duration(minutes: minutes)),
      );
    }
    // Recently used emoji, so the picker opens on a full grid as it does
    // for anyone who has used it (emoji_picker_flutter keeps them here).
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
      'recent',
      jsonEncode([
        for (final (i, emoji) in _recents.indexed)
          {
            'emoji': {
              'emoji': emoji,
              'name': 'recent $i',
              'hasSkinTone': false,
            },
            'counter': _recents.length - i,
          },
      ]),
    );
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
      // The Android chat list's launcher shortcuts.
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
    await AppSettings.matrixFeatureOverrides.setItem('{}');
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
          if (_emojiFont == null) {
            markTestSkipped(
              'No colour emoji font on this host (Segoe UI Emoji, Apple Color '
              'Emoji or Noto Color Emoji): the emoji would be empty boxes.',
            );
            return;
          }
          const dpr = 2.0;
          tester.view.physicalSize = frame.size * dpr;
          tester.view.devicePixelRatio = dpr;
          addTearDown(tester.view.reset);
          debugDisableShadows = false;
          PlatformInfos.debugOperatingSystem = frame.os;
          await AppSettings.matrixFeatureOverrides.setItem(
            jsonEncode({if (frame.stickers) 'customEmotes': 'show'}),
          );
          final prefs = await SharedPreferences.getInstance();
          final router = GoRouter(
            initialLocation: '/rooms/${drew.id}',
            routes: [
              GoRoute(
                path: '/rooms',
                builder: (_, _) => const ChatList(activeChat: null),
                routes: [
                  GoRoute(
                    path: ':roomid',
                    builder: (_, state) => frame.twoColumn
                        ? TwoColumnLayout(
                            mainView: ChatList(
                              activeChat: state.pathParameters['roomid'],
                              displayNavigationRail: true,
                            ),
                            sideView: ChatPage(
                              roomId: state.pathParameters['roomid']!,
                            ),
                          )
                        : ChatPage(roomId: state.pathParameters['roomid']!),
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
                  builder: (context, child) {
                    final theme = FluffyThemes.buildTheme(
                      context,
                      brightness,
                      _seed,
                    );
                    // The emoji font the host falls back to.
                    return Theme(
                      data: theme.copyWith(
                        textTheme: theme.textTheme.apply(
                          fontFamilyFallback: const [_emojiFallback],
                        ),
                      ),
                      child: child!,
                    );
                  },
                ),
              ),
            ),
          );
          await settle(tester);
          await settle(tester);
          await tester.tap(find.byKey(const ValueKey('composer-emoji')));
          await settle(tester);
          await settle(tester);
          final chat = tester.state<ChatController>(
            find.byType(ChatPageWithRoom),
          );
          expect(chat.showEmojiPicker, isTrue);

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
