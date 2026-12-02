// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

// ignore_for_file: depend_on_referenced_packages

// Mockup, not built: the chat list's width adjusted with a drag handle on
// the edge between the list and the chat card. Renders the real chat list,
// chat page, settings pages and theme, light and dark, to
// build/chat_list_resize/<theme>_<frame>.png:
//
//   1_today        the main window, 1300x820, as it is: the list at 380
//   2_hover        the pointer over the edge: the handle shows
//   3_min          dragged to the narrowest, 300
//   4_max          dragged to the widest, 560
//   5_released     let go at 460, and kept for the next start
//   6_tablet       a tablet in column mode, 1024x768, touch: the handle
//                  always shows
//   7_settings     settings, which use the same layout, at the same width
//
//   flutter test test/mockups/chat_list_resize_test.dart
//
// The layout is TwoColumnLayout's, copied here with the width as a
// parameter and the handle drawn on the edge.

import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:fluffychat/config/themes.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pages/chat/chat.dart';
import 'package:fluffychat/pages/chat_list/chat_list.dart';
import 'package:fluffychat/pages/settings/settings.dart';
import 'package:fluffychat/pages/settings_chat/settings_chat.dart';
import 'package:fluffychat/widgets/layouts/two_column_layout.dart';
import 'package:fluffychat/widgets/matrix.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../pages/chat_list/chat_list_fakes.dart';
import '../pages/settings/settings_fakes.dart';

const _out = 'build/chat_list_resize';
const _seed = Color(0xFF1A5AD7);

class _Matrix extends FakeMatrix {
  _Matrix(super.fakeClient, super.prefs);

  @override
  bool get isMultiAccount => false;
}

/// The proposal's numbers.
abstract final class _Widths {
  /// Today's width, which a double-click on the handle goes back to.
  static const double standard = FluffyThemes.columnWidth;

  /// The narrowest: an avatar, a name with the time beside it and one line
  /// of preview still fit, and the header's filter title and search.
  static const double min = 300;

  /// The widest, past which a row is mostly empty space.
  static const double max = 560;

  /// What the chat card keeps whatever the list's width: the width it has
  /// at the narrowest column-mode window today.
  static const double minCard = FluffyThemes.columnWidth;

  /// The list's width in a window [window] wide, for a stored [width]: a
  /// width above the standard gives way first as the window narrows, down
  /// to the standard, so the card is never narrower than it is today.
  static double effective(double width, double window, {required bool rail}) {
    final stored = width.clamp(min, max);
    if (stored <= standard) return stored;
    final room =
        window -
        (rail ? FluffyThemes.navRailWidth : 0) -
        TwoColumnLayout.cardInset -
        minCard;
    return math.max(standard, math.min(stored, room));
  }
}

/// The bottom sheet's drag handle (md.comp.sheet.bottom.docked.drag-handle:
/// 32dp by 4dp, on-surface-variant), turned upright for a vertical edge.
const _handleLength = 32.0;
const _handleThickness = 4.0;

enum _Handle { hidden, hover, dragging, touch }

/// TwoColumnLayout with the list [width] and a [handle] on the edge.
class _ResizableTwoColumn extends StatelessWidget {
  final Widget mainView;
  final Widget sideView;
  final bool hasNavigationRail;
  final double width;
  final _Handle handle;

  const _ResizableTwoColumn({
    required this.mainView,
    required this.sideView,
    required this.width,
    required this.handle,
    this.hasNavigationRail = true,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cardTheme = FluffyThemes.cardPaneTheme(theme);
    final listWidth =
        _Widths.effective(
          width,
          MediaQuery.sizeOf(context).width,
          rail: hasNavigationRail,
        ) +
        (hasNavigationRail ? FluffyThemes.navRailWidth : 0);
    return ScaffoldMessenger(
      child: Scaffold(
        body: Stack(
          children: [
            Row(
              children: [
                Container(
                  clipBehavior: Clip.antiAlias,
                  decoration: const BoxDecoration(),
                  width: listWidth,
                  child: mainView,
                ),
                Expanded(
                  child: Padding(
                    padding: const EdgeInsets.only(
                      right: TwoColumnLayout.cardInset,
                      bottom: TwoColumnLayout.cardInset,
                    ),
                    child: Theme(
                      data: cardTheme,
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(
                          TwoColumnLayout.cardRadius,
                        ),
                        child: Material(
                          color: cardTheme.colorScheme.surface,
                          child: sideView,
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
            if (handle != _Handle.hidden)
              Positioned(
                // In the margin between the rows and the card, centred
                // on the card's height.
                left: listWidth - 4 - _handleThickness / 2,
                top: 0,
                bottom: TwoColumnLayout.cardInset,
                width: _handleThickness,
                child: Center(
                  child: Container(
                    width: _handleThickness,
                    height: handle == _Handle.dragging
                        ? _handleLength * 1.5
                        : _handleLength,
                    decoration: ShapeDecoration(
                      shape: const StadiumBorder(),
                      color: handle == _Handle.dragging
                          ? theme.colorScheme.onSurface
                          : theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

enum _Frame {
  today('1_today', Size(1300, 820), null, _Handle.hidden),
  hover('2_hover', Size(1300, 820), _Widths.standard, _Handle.hover),
  narrowest('3_min', Size(1300, 820), _Widths.min, _Handle.dragging),
  widest('4_max', Size(1300, 820), _Widths.max, _Handle.dragging),
  released('5_released', Size(1300, 820), 460, _Handle.hidden),
  tablet('6_tablet', Size(1024, 768), 460, _Handle.touch),
  settings('7_settings', Size(1300, 820), 460, _Handle.hidden);

  final String file;
  final Size size;

  /// The list's width; null for today's layout.
  final double? width;
  final _Handle handle;

  const _Frame(this.file, this.size, this.width, this.handle);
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
    drew.setMessages([
      'Are we still on for Saturday?',
      'Yes! Kizuki on Clark at 7',
      'Perfect, I will book it',
      'Bring the umbrella, it is pouring',
      'Ha, will do',
    ], partner: '@imessage_drew:x', end: now);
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
        .setMockMessageHandler(
          'dev.flutter.pigeon.wakelock_plus_platform_interface.WakelockPlusApi.toggle',
          (_) async =>
              const StandardMessageCodec().encodeMessage(<Object?>[null]),
        );
  });

  tearDown(() => tearDownFakeChatList(client));

  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 6; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)),
      );
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  test('the proposal keeps the card at least as wide as today', () {
    // Just inside column mode, a stored width above the standard gives way.
    const window = 841.0;
    expect(FluffyThemes.isColumnModeByWidth(window), isTrue);
    expect(_Widths.effective(560, window, rail: true), _Widths.standard);
    // A narrow stored width stays as it is.
    expect(_Widths.effective(300, window, rail: true), 300);
    // In a wide window the stored width is kept, up to the widest.
    expect(_Widths.effective(460, 1300, rail: true), 460);
    expect(_Widths.effective(900, 1600, rail: true), _Widths.max);
  });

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
          final prefs = await SharedPreferences.getInstance();

          Widget layout(Widget main, Widget side, {bool rail = true}) {
            final width = frame.width;
            if (width == null) {
              return TwoColumnLayout(mainView: main, sideView: side);
            }
            return _ResizableTwoColumn(
              mainView: main,
              sideView: side,
              width: width,
              handle: frame.handle,
              hasNavigationRail: rail,
            );
          }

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
                    builder: (_, _) => layout(
                      const Settings(),
                      const SettingsChat(),
                      rail: false,
                    ),
                  ),
                  GoRoute(
                    path: ':roomid',
                    builder: (_, state) => layout(
                      ChatList(
                        activeChat: state.pathParameters['roomid'],
                        displayNavigationRail: true,
                      ),
                      ChatPage(roomId: state.pathParameters['roomid']!),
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
          frame == _Frame.tablet
              ? TargetPlatform.android
              : TargetPlatform.windows,
        ),
      );
    }
  }
}
