// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:fluffychat/utils/linux_title_bar.dart';
import 'package:fluffychat/utils/windows_shell_ffi.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

const _min = WindowControl.minimize;
const _max = WindowControl.maximize;
const _close = WindowControl.close;

void main() {
  group('WindowControlLayout.parse', () {
    test('puts names after the colon at the end', () {
      expect(
        WindowControlLayout.parse('appmenu:minimize,maximize,close'),
        const WindowControlLayout(end: [_min, _max, _close]),
      );
    });

    test('puts names before the colon at the start', () {
      expect(
        WindowControlLayout.parse('close,minimize,maximize:'),
        const WindowControlLayout(start: [_close, _min, _max]),
      );
    });

    test('GNOME default shows only close', () {
      expect(
        WindowControlLayout.parse('appmenu:close'),
        const WindowControlLayout(end: [_close]),
      );
    });

    test('without a colon every button is at the start', () {
      expect(
        WindowControlLayout.parse('close'),
        const WindowControlLayout(start: [_close]),
      );
    });

    test('leaves out names that are not buttons', () {
      expect(
        WindowControlLayout.parse('icon,spacer:menu, close ,bogus'),
        const WindowControlLayout(end: [_close]),
      );
      expect(WindowControlLayout.parse(''), const WindowControlLayout());
    });
  });

  test('TitleBarAction.parse knows the actions GTK runs', () {
    expect(
      TitleBarAction.parse('toggle-maximize'),
      TitleBarAction.toggleMaximize,
    );
    expect(TitleBarAction.parse('lower'), TitleBarAction.lower);
    expect(TitleBarAction.parse('menu'), TitleBarAction.menu);
    // GTK 3 ignores these too.
    expect(
      TitleBarAction.parse('toggle-maximize-horizontally'),
      TitleBarAction.none,
    );
  });

  group('Linux title bar', () {
    const channel = MethodChannel('dev.seam/title_bar');
    const windowManager = MethodChannel('window_manager');
    late List<String> calls;
    var maximized = false;

    setUp(() {
      calls = [];
      maximized = false;
      LinuxTitleBar.debugDrawn = true;
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(channel, (call) async {
        calls.add('title_bar.${call.method}');
        return null;
      });
      messenger.setMockMethodCallHandler(windowManager, (call) async {
        calls.add(call.method);
        return switch (call.method) {
          'isMaximized' => maximized,
          // Asked before a drag on a Windows test host.
          'isFullScreen' => false,
          _ => null,
        };
      });
    });

    tearDown(() {
      LinuxTitleBar.debugDrawn = null;
      LinuxTitleBar.settings.value = const LinuxTitleBarSettings();
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(channel, null);
      messenger.setMockMethodCallHandler(windowManager, null);
    });

    Future<void> pumpBar(WidgetTester tester) => tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Stack(
            children: const [
              Positioned.fill(child: WindowMoveArea(child: SizedBox.expand())),
              Positioned(
                left: 0,
                top: 0,
                height: 48,
                child: WindowButtons(atStart: true),
              ),
              Positioned(right: 0, top: 0, height: 48, child: WindowButtons()),
            ],
          ),
        ),
      ),
    );

    testWidgets('draws the buttons at the ends the layout names', (
      tester,
    ) async {
      LinuxTitleBar.settings.value = LinuxTitleBarSettings(
        layout: WindowControlLayout.parse('close:minimize,maximize'),
      );
      await pumpBar(tester);
      final buttons = find.byType(LinuxWindowControls);
      expect(buttons, findsNWidgets(2));
      expect(tester.widget<LinuxWindowControls>(buttons.first).controls, [
        _close,
      ]);
      expect(tester.widget<LinuxWindowControls>(buttons.last).controls, [
        _min,
        _max,
      ]);
      // The close button sits the header bar's padding in from the left
      // edge, the others as far in from the right.
      expect(
        tester.getTopLeft(buttons.first).dx,
        LinuxWindowControls.edgeInset,
      );
      expect(
        tester.getTopRight(buttons.last).dx,
        800 - LinuxWindowControls.edgeInset,
      );
      expect(WindowsChrome.startButtonsWidth, 7 + 34);
      expect(WindowsChrome.endButtonsWidth, 7 + 34 + 3 + 34);
      expect(WindowsChrome.avatarInset, 7 + 34 + 3 + 34 + 8);

      // The close button at the left closes the window.
      await tester.tap(find.byType(LinuxWindowControls).first);
      expect(calls, contains('close'));
    });

    testWidgets('follows a change of layout', (tester) async {
      await pumpBar(tester);
      expect(find.byType(LinuxWindowControls), findsOneWidget);
      LinuxTitleBar.settings.value = const LinuxTitleBarSettings(
        layout: WindowControlLayout(),
      );
      await tester.pump();
      expect(find.byType(LinuxWindowControls), findsNothing);
      expect(WindowsChrome.avatarInset, 8);
    });

    testWidgets('runs the desktop title bar actions on clicks', (tester) async {
      LinuxTitleBar.settings.value = const LinuxTitleBarSettings(
        middleClick: TitleBarAction.lower,
      );
      await pumpBar(tester);
      const empty = Offset(400, 300);

      await tester.tapAt(empty, buttons: kSecondaryButton);
      await tester.pump();
      expect(calls, contains('title_bar.showWindowMenu'));

      await tester.tapAt(empty, buttons: kTertiaryButton);
      await tester.pump();
      expect(calls, contains('title_bar.lower'));

      calls.clear();
      await tester.tapAt(empty);
      await tester.pump(const Duration(milliseconds: 50));
      await tester.tapAt(empty);
      await tester.pumpAndSettle();
      expect(calls, containsAllInOrder(['isMaximized', 'maximize']));

      calls.clear();
      await tester.drag(find.byType(LinuxTitleBarArea), const Offset(40, 0));
      await tester.pump(kDoubleTapTimeout);
      expect(calls, contains('startDragging'));
    });
  });
}
