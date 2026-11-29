// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:fluffychat/utils/app_zoom/app_zoom_controller.dart';
import 'package:fluffychat/widgets/app_zoom_scope.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  late AppZoomController zoom;

  setUp(() => zoom = AppZoomController(enabled: true));
  tearDown(() => zoom.dispose());

  /// An app with a text field focused, as the keys are typed in one.
  Future<void> pumpApp(
    WidgetTester tester, {
    AppZoomController? controller,
    bool? useMeta,
    Widget? child,
  }) async {
    await tester.pumpWidget(
      MaterialApp(
        builder: (context, app) => AppZoomScope(
          controller: controller ?? zoom,
          useMeta: useMeta,
          child: app!,
        ),
        home: Scaffold(body: child ?? const TextField(autofocus: true)),
      ),
    );
    await tester.pump();
  }

  /// Presses [key] with [modifier] held, as a keyboard does.
  Future<void> chord(
    WidgetTester tester,
    LogicalKeyboardKey key, {
    LogicalKeyboardKey modifier = LogicalKeyboardKey.control,
    bool shift = false,
  }) async {
    await tester.sendKeyDownEvent(modifier);
    if (shift) await tester.sendKeyDownEvent(LogicalKeyboardKey.shift);
    // The plus character has no physical key of its own; a keyboard types it
    // with the one that carries the equal sign.
    await tester.sendKeyEvent(
      key,
      physicalKey: key == LogicalKeyboardKey.add
          ? PhysicalKeyboardKey.equal
          : null,
    );
    if (shift) await tester.sendKeyUpEvent(LogicalKeyboardKey.shift);
    await tester.sendKeyUpEvent(modifier);
    await tester.pump();
  }

  group('zoom in', () {
    for (final (name, key, shift) in [
      ('equal', LogicalKeyboardKey.equal, false),
      ('Shift and equal', LogicalKeyboardKey.equal, true),
      ('add', LogicalKeyboardKey.add, false),
      (
        'Shift and add, as a US keyboard types plus',
        LogicalKeyboardKey.add,
        true,
      ),
      ('numpad add', LogicalKeyboardKey.numpadAdd, false),
    ]) {
      testWidgets('Ctrl and $name', (tester) async {
        await pumpApp(tester);
        await chord(tester, key, shift: shift);
        expect(zoom.percent, 110);
      });
    }
  });

  group('zoom out', () {
    for (final (name, key) in [
      ('minus', LogicalKeyboardKey.minus),
      ('numpad subtract', LogicalKeyboardKey.numpadSubtract),
    ]) {
      testWidgets('Ctrl and $name', (tester) async {
        await pumpApp(tester);
        await chord(tester, key);
        expect(zoom.percent, 90);
      });
    }
  });

  group('reset', () {
    for (final (name, key, shift) in [
      ('0', LogicalKeyboardKey.digit0, false),
      (
        'Shift and 0, as an AZERTY keyboard types it',
        LogicalKeyboardKey.digit0,
        true,
      ),
      ('numpad 0', LogicalKeyboardKey.numpad0, false),
    ]) {
      testWidgets('Ctrl and $name', (tester) async {
        zoom = AppZoomController(enabled: true, initial: 1.5);
        await pumpApp(tester);
        await chord(tester, key, shift: shift);
        expect(zoom.percent, 100);
      });
    }
  });

  testWidgets('the keys alone do nothing', (tester) async {
    await pumpApp(tester);
    await tester.sendKeyEvent(LogicalKeyboardKey.equal);
    await tester.sendKeyEvent(LogicalKeyboardKey.minus);
    expect(zoom.changes, 0);
  });

  testWidgets('Alt does not stand in for Ctrl', (tester) async {
    await pumpApp(tester);
    await chord(
      tester,
      LogicalKeyboardKey.equal,
      modifier: LogicalKeyboardKey.alt,
    );
    expect(zoom.changes, 0);
  });

  testWidgets('on macOS Cmd zooms and Ctrl does not', (tester) async {
    await pumpApp(tester, useMeta: true);
    await chord(tester, LogicalKeyboardKey.equal);
    expect(zoom.changes, 0);
    await chord(
      tester,
      LogicalKeyboardKey.equal,
      modifier: LogicalKeyboardKey.meta,
    );
    expect(zoom.percent, 110);
  });

  testWidgets('macOS is the default for Cmd', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
    try {
      await pumpApp(tester);
      await chord(
        tester,
        LogicalKeyboardKey.minus,
        modifier: LogicalKeyboardKey.meta,
      );
      expect(zoom.percent, 90);
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  });

  testWidgets('a view that handles the keys itself keeps them', (tester) async {
    await pumpApp(tester);
    zoom.suppress();
    await chord(tester, LogicalKeyboardKey.equal);
    expect(zoom.changes, 0);
    zoom.releaseSuppression();
    await chord(tester, LogicalKeyboardKey.equal);
    expect(zoom.percent, 110);
  });

  testWidgets('on a platform that does not zoom the key goes on', (
    tester,
  ) async {
    final keys = <LogicalKeyboardKey>[];
    final off = AppZoomController(enabled: false);
    await pumpApp(
      tester,
      controller: off,
      child: Focus(
        autofocus: true,
        onKeyEvent: (node, event) {
          if (event is KeyDownEvent) keys.add(event.logicalKey);
          return KeyEventResult.ignored;
        },
        child: const SizedBox.expand(),
      ),
    );
    await chord(tester, LogicalKeyboardKey.equal);
    expect(off.changes, 0);
    expect(keys, contains(LogicalKeyboardKey.equal));
  });

  group('the chip', () {
    testWidgets('shows the new level and goes away', (tester) async {
      await pumpApp(tester);
      expect(find.byKey(const ValueKey('app-zoom-chip')), findsOneWidget);
      expect(
        tester.widget<AnimatedOpacity>(find.byType(AnimatedOpacity)).opacity,
        0,
      );
      await chord(tester, LogicalKeyboardKey.equal);
      await chord(tester, LogicalKeyboardKey.equal);
      expect(find.text('125%'), findsOneWidget);
      expect(
        tester.widget<AnimatedOpacity>(find.byType(AnimatedOpacity)).opacity,
        1,
      );
      await tester.pump(
        AppZoomScope.chipDuration + const Duration(milliseconds: 1),
      );
      expect(
        tester.widget<AnimatedOpacity>(find.byType(AnimatedOpacity)).opacity,
        0,
      );
    });

    testWidgets('shows at the end of the steps too', (tester) async {
      zoom = AppZoomController(enabled: true, initial: 2.0);
      await pumpApp(tester);
      await chord(tester, LogicalKeyboardKey.equal);
      expect(find.text('200%'), findsOneWidget);
      expect(
        tester.widget<AnimatedOpacity>(find.byType(AnimatedOpacity)).opacity,
        1,
      );
      await tester.pump(
        AppZoomScope.chipDuration + const Duration(milliseconds: 1),
      );
    });

    testWidgets('does not take the pointer', (tester) async {
      await pumpApp(tester);
      await chord(tester, LogicalKeyboardKey.equal);
      expect(
        find.ancestor(
          of: find.byKey(const ValueKey('app-zoom-chip')),
          matching: find.byType(IgnorePointer),
        ),
        findsWidgets,
      );
      await tester.pump(
        AppZoomScope.chipDuration + const Duration(milliseconds: 1),
      );
    });
  });

  group('the app below', () {
    /// Pumps an app whose root, just inside the scope, counts how often its
    /// state is created: the app's own widgets above its pages, such as the
    /// Windows title bar, which keep a registration with what is below.
    Future<void> pumpCounted(WidgetTester tester, List<int> created) async {
      await tester.pumpWidget(
        MaterialApp(
          builder: (context, app) =>
              AppZoomScope(controller: zoom, child: _Counted(created, app!)),
          home: const Scaffold(),
        ),
      );
      await tester.pump();
    }

    for (final (name, change) in [
      ('in', (AppZoomController c) => c.zoomIn()),
      ('out', (AppZoomController c) => c.zoomOut()),
      (
        'back to 100%',
        (AppZoomController c) => c
          ..zoomIn()
          ..reset(),
      ),
    ]) {
      testWidgets('keeps its state when zooming $name', (tester) async {
        final created = <int>[];
        await pumpCounted(tester, created);
        expect(created, [0]);
        change(zoom);
        await tester.pump();
        await tester.pump(AppZoomScope.chipDuration);
        expect(created, [0], reason: 'the state was created again');
      });
    }
  });

  group('MediaQuery', () {
    Future<MediaQueryData> measure(WidgetTester tester) async {
      late MediaQueryData seen;
      tester.view.physicalSize = const Size(2000, 1000);
      tester.view.devicePixelRatio = 2;
      addTearDown(tester.view.reset);
      await pumpApp(
        tester,
        child: Builder(
          builder: (context) {
            seen = MediaQuery.of(context);
            return const SizedBox.expand();
          },
        ),
      );
      return seen;
    }

    testWidgets('is the platform\'s at 100%', (tester) async {
      final data = await measure(tester);
      expect(data.size, const Size(1000, 500));
      expect(data.devicePixelRatio, 2);
    });

    testWidgets('shrinks the size and raises the ratio when zoomed', (
      tester,
    ) async {
      zoom = AppZoomController(enabled: true, initial: 2.0);
      final data = await measure(tester);
      expect(data.size, const Size(500, 250));
      expect(data.devicePixelRatio, 4);
    });

    testWidgets('follows a change', (tester) async {
      await measure(tester);
      zoom.zoomIn();
      await tester.pump();
      final context = tester.element(find.byType(SizedBox).last);
      expect(MediaQuery.sizeOf(context).width, closeTo(1000 / 1.1, 0.01));
      await tester.pump(
        AppZoomScope.chipDuration + const Duration(milliseconds: 1),
      );
    });
  });
}

class _Counted extends StatefulWidget {
  final List<int> created;
  final Widget child;

  const _Counted(this.created, this.child);

  @override
  State<_Counted> createState() => _CountedState();
}

class _CountedState extends State<_Counted> {
  @override
  void initState() {
    super.initState();
    widget.created.add(widget.created.length);
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
