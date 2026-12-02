// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

// ignore_for_file: depend_on_referenced_packages

// Mockup, not built: the composer's emoji picker as a popover anchored to
// the emoji button on desktops, against the inline panel it is today.
// Renders the real chat page, chat list and theme, light and dark, to
// build/emoji_popover/<theme>_<frame>.png:
//
//   1_today         Windows main window, 1300x820, a chat with stickers:
//                   today's inline panel, the composer's width, half the
//                   window high
//   2_popover       the same window and chat without stickers: the popover
//   3_window_480    a chat window at its default 480x720
//   3b_window_320   a chat window at its minimum width, 320: the clamp
//   4_stickers      as 2 with the Stickers tab
//   5_phone         a phone, 412x915, a chat with stickers: the inline
//                   panel in the keyboard's place, unchanged
//
//   flutter test test/mockups/emoji_popover_test.dart
//
// The popover's content is the picker ChatEmojiPicker shows (its tabs, its
// EmojiPicker config with nine columns, StickerPickerDialog), drawn here in
// an overlay over the real page. The emoji button's selected state is drawn
// over the real button.

import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:emoji_picker_flutter/emoji_picker_flutter.dart';
import 'package:fluffychat/config/setting_keys.dart';
import 'package:fluffychat/config/themes.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pages/chat/chat.dart';
import 'package:fluffychat/pages/chat/chat_emoji_picker.dart';
import 'package:fluffychat/pages/chat/chat_input_row.dart';
import 'package:fluffychat/pages/chat/sticker_picker_dialog.dart';
import 'package:fluffychat/pages/chat_list/chat_list.dart';
import 'package:fluffychat/utils/native_emoji_picker.dart';
import 'package:fluffychat/widgets/layouts/two_column_layout.dart';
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

const _out = 'build/emoji_popover';

const _recents = [
  '😂', '❤️', '👍', '😭', '🙏', '😊', '🔥', '😍', '🎉', '🥰', //
  '😅', '👀', '🤣', '✨', '💀', '😘', '🙌', '😁', '👏', '💯', //
  '🤔', '😎', '🥺', '😢', '😆', '😉', '🤗', '💙',
];
const _seed = Color(0xFF1A5AD7);

class _Matrix extends FakeMatrix {
  _Matrix(super.fakeClient, super.prefs);

  @override
  bool get isMultiAccount => false;
}

/// The proposal's numbers.
abstract final class _Popover {
  /// Nine columns of 40 dp cells at the picker's 28 dp emoji.
  static const double width = 360;

  /// Nine rows and part of a tenth under the category bar, so the grid
  /// reads as one that scrolls; the Stickers tab, when there, comes out of
  /// the same height, so the popover does not change size between chats.
  static const double height = 420;

  /// Between the composer's pill and the popover.
  static const double gap = 8;

  /// The least the popover keeps from the window's edges when it is
  /// clamped.
  static const double inset = 12;

  /// md.comp.menus.container.shape (Menus, M3 Expressive): 16dp corner.
  static const double radius = 16;
}

/// The popover over the page: [button] is the composer's emoji button and
/// [pill] the composer's pill, both in global coordinates.
class _EmojiPopover extends StatelessWidget {
  final Rect button;
  final Rect pill;
  final Room room;
  final bool stickers;

  const _EmojiPopover({
    required this.button,
    required this.pill,
    required this.room,
    required this.stickers,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final window = MediaQuery.sizeOf(context);
    // The right edge of the 24 dp glyph in the 48 dp button.
    final iconRight = button.center.dx + 12;
    final width = math.min(_Popover.width, window.width - 2 * _Popover.inset);
    final left = (iconRight - width).clamp(
      _Popover.inset,
      window.width - _Popover.inset - width,
    );
    final bottom = pill.top - _Popover.gap;
    final height = math.min(_Popover.height, bottom - _Popover.inset);
    final surface = FluffyThemes.menuColor(theme.colorScheme);
    return Stack(
      children: [
        // The emoji button selected while the popover is open: the filled
        // icon in primary, md.comp.icon-button.standard.selected.icon.color.
        Positioned.fromRect(
          rect: button,
          child: Center(
            child: Container(
              width: ComposerIconButton.size,
              height: ComposerIconButton.size,
              decoration: BoxDecoration(
                color: theme.colorScheme.surfaceContainer,
                shape: BoxShape.circle,
              ),
              child: Icon(Icons.add_reaction, color: theme.colorScheme.primary),
            ),
          ),
        ),
        Positioned(
          left: left,
          top: bottom - height,
          width: width,
          height: height,
          child: Material(
            color: surface,
            surfaceTintColor: Colors.transparent,
            elevation: FluffyThemes.menuElevation,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(_Popover.radius),
            ),
            clipBehavior: Clip.antiAlias,
            child: DefaultTabController(
              length: stickers ? 2 : 1,
              child: Column(
                children: [
                  if (stickers)
                    TabBar(
                      tabs: [
                        Tab(text: L10n.of(context).emojis),
                        Tab(text: L10n.of(context).stickers),
                      ],
                    ),
                  Expanded(
                    child: TabBarView(
                      children: [
                        EmojiPicker(
                          onEmojiSelected: (_, _) {},
                          config: Config(
                            locale: Localizations.localeOf(context),
                            emojiViewConfig: EmojiViewConfig(
                              columns: 9,
                              noRecents: const NoRecent(),
                              backgroundColor: surface,
                            ),
                            bottomActionBarConfig: const BottomActionBarConfig(
                              enabled: false,
                            ),
                            categoryViewConfig: CategoryViewConfig(
                              backspaceColor: theme.colorScheme.primary,
                              iconColor: theme.colorScheme.primary.withAlpha(
                                128,
                              ),
                              iconColorSelected: theme.colorScheme.primary,
                              indicatorColor: theme.colorScheme.primary,
                              backgroundColor: surface,
                            ),
                          ),
                        ),
                        if (stickers)
                          StickerPickerDialog(room: room, onSelected: (_) {}),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ],
    );
  }
}

enum _Frame {
  today('1_today', Size(1300, 820), twoColumn: true, stickers: true),
  wide('2_popover', Size(1300, 820), twoColumn: true, popover: true),
  window480('3_window_480', Size(480, 720), popover: true),
  window320('3b_window_320', Size(320, 720), popover: true),
  withStickers(
    '4_stickers',
    Size(1300, 820),
    twoColumn: true,
    stickers: true,
    popover: true,
  ),
  onPhone('5_phone', Size(412, 915), stickers: true, phone: true);

  final String file;
  final Size size;
  final bool twoColumn;
  final bool stickers;
  final bool popover;
  final bool phone;

  const _Frame(
    this.file,
    this.size, {
    this.twoColumn = false,
    this.stickers = false,
    this.popover = false,
    this.phone = false,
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
    final emoji = File(r'C:\Windows\Fonts\seguiemj.ttf');
    expect(emoji.existsSync(), isTrue, reason: emoji.path);
    // Under the name the theme's fallback uses, and under the one the
    // emoji picker asks for on Windows.
    for (final family in ['SegoeEmoji', 'Segoe UI Emoji']) {
      await (FontLoader(family)..addFont(
            Future.value(ByteData.sublistView(emoji.readAsBytesSync())),
          ))
          .load();
    }
  });

  setUp(() async {
    client = await setUpFakeChatList('emoji popover');
    final now = DateTime.now();
    drew = addFakeChat(
      client,
      '!drew:x',
      'Drew Andersen',
      partner: '@imessage_drew:x',
      lastMessageTime: now,
    );
    addFakeBridge(drew);
    drew.setMessages([
      'Are we still on for Saturday?',
      'Yes! Kizuki on Clark at 7',
      'Perfect, I will book it',
      'Bring the umbrella, it is pouring',
      'Ha, will do',
    ], partner: '@imessage_drew:x', end: now);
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
            'emoji': {'emoji': emoji, 'name': 'recent $i', 'hasSkinTone': false},
            'counter': _recents.length - i,
          },
      ]),
    );
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMessageHandler(
          'dev.flutter.pigeon.wakelock_plus_platform_interface.WakelockPlusApi.toggle',
          (_) async =>
              const StandardMessageCodec().encodeMessage(<Object?>[null]),
        );
  });

  tearDown(() async {
    NativeEmojiPicker.debugSupported = null;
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
          const dpr = 2.0;
          tester.view.physicalSize = frame.size * dpr;
          tester.view.devicePixelRatio = dpr;
          addTearDown(tester.view.reset);
          debugDisableShadows = false;
          // Windows and macOS open their own picker from the button; the
          // phones show the button only beside stickers.
          NativeEmojiPicker.debugSupported = !frame.phone;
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
                    // The emoji font Windows falls back to.
                    return Theme(
                      data: theme.copyWith(
                        textTheme: theme.textTheme.apply(
                          fontFamilyFallback: const ['SegoeEmoji'],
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

          final emojiButton = find.byKey(const ValueKey('composer-emoji'));
          expect(emojiButton, findsOneWidget);
          final chat = tester.state<ChatController>(
            find.byType(ChatPageWithRoom),
          );
          if (frame.popover) {
            // The pill: the smallest Material around the input row.
            final pill = find
                .ancestor(
                  of: find.byType(ChatInputRow),
                  matching: find.byType(Material),
                )
                .evaluate()
                .map((element) {
                  final box = element.renderObject! as RenderBox;
                  return box.localToGlobal(Offset.zero) & box.size;
                })
                .reduce((a, b) => a.height <= b.height ? a : b);
            final entry = OverlayEntry(
              builder: (_) => _EmojiPopover(
                button: tester.getRect(emojiButton),
                pill: pill,
                room: chat.room,
                stickers: frame.stickers,
              ),
            );
            Overlay.of(
              tester.element(emojiButton),
              rootOverlay: true,
            ).insert(entry);
            addTearDown(entry.remove);
          } else {
            // Today's button: with stickers it opens the inline panel.
            await tester.tap(emojiButton);
          }
          await settle(tester);
          await settle(tester);
          if (!frame.popover) expect(chat.showEmojiPicker, isTrue);

          final boundary = tester.renderObject<RenderRepaintBoundary>(
            find.byKey(const ValueKey('shot')),
          );
          await tester.runAsync(() async {
            final image = await boundary.toImage(pixelRatio: dpr);
            final bytes = await image.toByteData(
              format: ui.ImageByteFormat.png,
            );
            image.dispose();
            File('$_out/${brightness.name}_${frame.file}.png')
              ..createSync(recursive: true)
              ..writeAsBytesSync(bytes!.buffer.asUint8List());
          });
          await tester.pumpWidget(const SizedBox());
          await tester.pump(const Duration(seconds: 11));
          debugDisableShadows = true;
        },
        variant: TargetPlatformVariant.only(
          frame.phone ? TargetPlatform.android : TargetPlatform.windows,
        ),
      );
    }
  }
}
