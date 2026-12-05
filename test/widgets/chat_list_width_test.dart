// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:math' as math;

import 'package:fluffychat/config/setting_keys.dart';
import 'package:fluffychat/config/themes.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/utils/platform_infos.dart';
import 'package:fluffychat/widgets/layouts/two_column_layout.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// The chat list's width in column mode, which a drag handle on its edge
/// with the chat card adjusts.
void main() {
  const rail = FluffyThemes.navRailWidth;
  final handle = find.byKey(const ValueKey('chat-list-width-handle'));
  final main = find.byKey(const ValueKey('main'));
  final side = find.byKey(const ValueKey('side'));

  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    await AppSettings.init(loadWebConfigFile: false);
  });

  setUp(() async {
    PlatformInfos.debugOperatingSystem = 'windows';
    await AppSettings.store.remove(AppSettings.chatListWidth.key);
    await AppSettings.store.remove(AppSettings.chatListCustomWidth.key);
  });

  tearDown(() async {
    PlatformInfos.debugOperatingSystem = null;
    await AppSettings.store.remove(AppSettings.chatListWidth.key);
    await AppSettings.store.remove(AppSettings.chatListCustomWidth.key);
  });

  /// The layout in a window [width] wide, with the rail when [withRail].
  Future<void> pump(
    WidgetTester tester, {
    double width = 1300,
    bool withRail = true,
  }) async {
    tester.view.physicalSize = Size(width, 820);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: L10n.localizationsDelegates,
        supportedLocales: L10n.supportedLocales,
        home: TwoColumnLayout(
          hasNavigationRail: withRail,
          mainView: const ColoredBox(
            key: ValueKey('main'),
            color: Colors.white,
          ),
          sideView: const ColoredBox(key: ValueKey('side'), color: Colors.grey),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  /// The list's width, the rail left out.
  double listWidth(WidgetTester tester, {bool withRail = true}) =>
      tester.getSize(main).width - (withRail ? rail : 0);

  Future<void> drag(WidgetTester tester, double dx) async {
    await tester.drag(handle, Offset(dx, 0), kind: PointerDeviceKind.mouse);
    await tester.pumpAndSettle();
  }

  testWidgets('starts at the standard 380', (tester) async {
    await pump(tester);
    expect(listWidth(tester), 380);
  });

  testWidgets('a drag narrows it down to 300 and stops there', (tester) async {
    await pump(tester);
    await drag(tester, -40);
    expect(listWidth(tester), 340);
    await drag(tester, -300);
    expect(listWidth(tester), 300);
  });

  testWidgets('a drag widens it up to 560 and stops there', (tester) async {
    await pump(tester);
    await drag(tester, 500);
    expect(listWidth(tester), 560);
  });

  testWidgets('the width is kept for the next start, and settings take it '
      'too', (tester) async {
    await pump(tester);
    await drag(tester, 80);
    expect(listWidth(tester), 460);
    expect(AppSettings.chatListWidth.value, 460);

    await tester.pumpWidget(const SizedBox());
    await pump(tester);
    expect(listWidth(tester), 460);

    // Settings: the same layout without the rail.
    await tester.pumpWidget(const SizedBox());
    await pump(tester, withRail: false);
    expect(listWidth(tester, withRail: false), 460);
  });

  testWidgets('a double-click goes back to 380, and another to the width '
      'before', (tester) async {
    await pump(tester);
    await drag(tester, 80);
    await tester.tap(handle, kind: PointerDeviceKind.mouse);
    await tester.pump(kDoubleTapMinTime);
    await tester.tap(handle, kind: PointerDeviceKind.mouse);
    await tester.pumpAndSettle();
    expect(listWidth(tester), 380);

    await tester.tap(handle, kind: PointerDeviceKind.mouse);
    await tester.pump(kDoubleTapMinTime);
    await tester.tap(handle, kind: PointerDeviceKind.mouse);
    await tester.pumpAndSettle();
    expect(listWidth(tester), 460);
  });

  testWidgets('the keyboard moves it: arrows by 8, with Shift by 40, Home '
      'and End to the ends, Enter and Space between 380 and the width '
      'before', (tester) async {
    await pump(tester);
    // Tab reaches it; nothing else here takes focus.
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pump();

    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pump();
    expect(listWidth(tester), 388);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
    await tester.pump();
    expect(listWidth(tester), 380);

    await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
    await tester.pump();
    expect(listWidth(tester), 420);

    await tester.sendKeyEvent(LogicalKeyboardKey.home);
    await tester.pump();
    expect(listWidth(tester), 300);
    await tester.sendKeyEvent(LogicalKeyboardKey.end);
    await tester.pump();
    expect(listWidth(tester), 560);

    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump();
    expect(listWidth(tester), 380);
    await tester.sendKeyEvent(LogicalKeyboardKey.space);
    await tester.pump();
    expect(listWidth(tester), 560);
    expect(AppSettings.chatListWidth.value, 560);
  });

  testWidgets('it is a slider to a screen reader', (tester) async {
    final semantics = tester.ensureSemantics();
    await pump(tester);
    expect(
      tester.getSemantics(handle),
      matchesSemantics(
        label: 'Chat list width',
        value: '380',
        increasedValue: '388',
        decreasedValue: '372',
        isSlider: true,
        isFocusable: true,
        hasFocusAction: true,
        hasIncreaseAction: true,
        hasDecreaseAction: true,
      ),
    );
    semantics.dispose();
  });

  group('as the window narrows', () {
    for (final (window, stored, shown) in [
      // Room for all of it.
      (1300.0, 560.0, 560.0),
      // The card keeps 380: 900 - 80 - 8 - 380.
      (900.0, 560.0, 432.0),
      // Just inside column mode a wide list is back to the standard.
      (841.0, 560.0, 380.0),
      // A narrow one stays as it is.
      (841.0, 300.0, 300.0),
    ]) {
      testWidgets('$stored shows as $shown in a window $window wide', (
        tester,
      ) async {
        await AppSettings.chatListWidth.setItem(stored);
        await pump(tester, width: window);
        expect(listWidth(tester), shown);
        // The card keeps the standard width, or where the window has no
        // room for that the width it has with the list at the standard.
        final atStandard = window - rail - 380 - TwoColumnLayout.cardInset;
        expect(
          tester.getSize(side).width,
          greaterThanOrEqualTo(math.min(380, atStandard) - 0.001),
        );
      });
    }
  });

  test('the column-mode threshold stays at 840 whatever the width', () async {
    await AppSettings.chatListWidth.setItem(560);
    expect(FluffyThemes.isColumnModeByWidth(840), isFalse);
    expect(FluffyThemes.isColumnModeByWidth(841), isTrue);
  });

  group('the handle', () {
    double opacity(WidgetTester tester) => tester
        .widget<AnimatedOpacity>(
          find.descendant(of: handle, matching: find.byType(AnimatedOpacity)),
        )
        .opacity;

    testWidgets('shows for a mouse over the edge, on a 12 wide strip', (
      tester,
    ) async {
      await pump(tester);
      expect(tester.getSize(handle).width, 12);
      expect(opacity(tester), 0);
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      addTearDown(mouse.removePointer);
      await mouse.addPointer(location: tester.getCenter(handle));
      await tester.pumpAndSettle();
      expect(opacity(tester), 1);
      // The resize cursor.
      expect(
        tester
            .widget<MouseRegion>(
              find
                  .descendant(of: handle, matching: find.byType(MouseRegion))
                  .first,
            )
            .cursor,
        SystemMouseCursors.resizeColumn,
      );
    });

    testWidgets('always shows on a tablet, with a 48 wide target', (
      tester,
    ) async {
      PlatformInfos.debugOperatingSystem = 'android';
      await pump(tester, width: 1024);
      expect(opacity(tester), 1);
      expect(tester.getSize(handle).width, 48);
    });
  });
}
