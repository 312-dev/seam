// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:fluffychat/utils/firm_press.dart';
import 'package:fluffychat/utils/haptics.dart';
import 'package:fluffychat/utils/platform_infos.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

/// The haptic that builds while a long press is held on towards a peek,
/// where the screen reports no usable pressure (an iPhone without 3D
/// Touch, an Android screen whose pressure does not vary): `peekRamp` from
/// nothing over [FirmPressGate.extendedHold], stopped by `peekRampStop`
/// the moment the hold is given up, and ended by the peek's heavy haptic.
/// A screen with usable pressure peeks by pressing harder and gets no ramp
/// for holding on.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const at = Offset(100, 200);
  const stop = 'peekRampStop';
  const heavy = 'heavyImpact';
  const hold = FirmPressGate.extendedHold;

  /// The calls of the haptics channel and of `HapticFeedback`, in order:
  /// `peekRamp` as a record of its arguments, the rest by name.
  late List<Object> calls;
  late List<bool> peeks;
  late bool deepPressSupported;
  late Haptics previousHaptics;

  setUp(() {
    calls = [];
    peeks = [];
    deepPressSupported = false;
    previousHaptics = Haptics.instance;
    Haptics.instance = Haptics(enabled: () => true);
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(
      const MethodChannel('chat.fluffy.fluffychat/haptics'),
      (call) async {
        final args = call.arguments;
        calls.add(
          call.method == 'peekRamp' && args is Map
              ? (
                  from: (args['from'] as num).toDouble(),
                  ms: args['durationMs'] as int,
                )
              : call.method,
        );
        return true;
      },
    );
    messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'HapticFeedback.vibrate') {
        calls.add((call.arguments as String).split('.').last);
      }
      return null;
    });
    messenger.setMockMethodCallHandler(
      const MethodChannel(FirmPress.channelName),
      (call) async =>
          call.method == 'isDeepPressSupported' ? deepPressSupported : null,
    );
  });

  tearDown(() {
    Haptics.instance = previousHaptics;
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(
      const MethodChannel('chat.fluffy.fluffychat/haptics'),
      null,
    );
    messenger.setMockMethodCallHandler(SystemChannels.platform, null);
    messenger.setMockMethodCallHandler(
      const MethodChannel(FirmPress.channelName),
      null,
    );
  });

  /// The app's own service for the platform under test: asked about deep
  /// press on Android only.
  Future<FirmPressGate> gate() async {
    final press = FirmPress();
    await press.ensureInitialized();
    return FirmPressGate(
      service: press,
      onPeek: (pointer, position, {required afterLongPress}) =>
          peeks.add(afterLongPress),
    );
  }

  PointerDownEvent down({int pointer = 1, double pressure = 1}) =>
      PointerDownEvent(
        pointer: pointer,
        position: at,
        pressure: pressure,
        pressureMin: 0,
      );

  List<Object> ramps() => calls.whereType<({double from, int ms})>().toList();

  final phones = TargetPlatformVariant({
    TargetPlatform.iOS,
    TargetPlatform.android,
  });

  testWidgets('a long press held on ramps from nothing over the hold, then '
      'the heavy haptic peeks', (tester) async {
    final g = await gate();
    g.pointerDown(down());
    expect(calls, isEmpty);
    expect(g.claimLongPress(), isTrue);
    expect(calls, [(from: 0.0, ms: hold.inMilliseconds)]);
    await tester.pump(hold - const Duration(milliseconds: 1));
    expect(calls, hasLength(1));
    expect(peeks, isEmpty);
    await tester.pump(const Duration(milliseconds: 1));
    expect(calls, [(from: 0.0, ms: 600), stop, heavy]);
    expect(peeks, [true]);
    g.pointerUp(const PointerUpEvent(pointer: 1, position: at));
    expect(calls, hasLength(3));
    g.dispose();
  }, variant: phones);

  testWidgets('a deep press capable Android without varying pressure ramps '
      'on the hold too', (tester) async {
    deepPressSupported = true;
    final g = await gate();
    g.pointerDown(down());
    g.claimLongPress();
    expect(ramps(), [(from: 0.0, ms: 600)]);
    await tester.pump(hold);
    expect(calls.sublist(1), [stop, heavy]);
    g.dispose();
  }, variant: TargetPlatformVariant.only(TargetPlatform.android));

  group('giving up the hold stops it at once and peeks nothing:', () {
    Future<void> givesUp(
      WidgetTester tester,
      void Function(FirmPressGate gate) giveUp,
    ) async {
      final g = await gate();
      g.pointerDown(down());
      g.claimLongPress();
      await tester.pump(const Duration(milliseconds: 300));
      expect(calls, hasLength(1));
      giveUp(g);
      expect(calls, [(from: 0.0, ms: 600), stop]);
      await tester.pump(const Duration(seconds: 2));
      expect(calls, hasLength(2));
      expect(peeks, isEmpty);
      g.dispose();
    }

    testWidgets('lifting the finger', (tester) async {
      await givesUp(
        tester,
        (g) => g.pointerUp(const PointerUpEvent(pointer: 1, position: at)),
      );
    }, variant: phones);

    testWidgets('moving past the touch slop, as a drag or scroll does', (
      tester,
    ) async {
      await givesUp(
        tester,
        (g) => g.pointerMove(
          PointerMoveEvent(
            pointer: 1,
            position: at + const Offset(0, kTouchSlop + 1),
          ),
        ),
      );
    }, variant: phones);

    testWidgets('a cancelled touch', (tester) async {
      await givesUp(
        tester,
        (g) =>
            g.pointerCancel(const PointerCancelEvent(pointer: 1, position: at)),
      );
    }, variant: phones);

    testWidgets('a second finger on the widget', (tester) async {
      await givesUp(tester, (g) => g.pointerDown(down(pointer: 2)));
    }, variant: phones);

    testWidgets('the widget going away', (tester) async {
      await givesUp(tester, (g) => g.dispose());
    }, variant: phones);
  });

  testWidgets('a move within the touch slop keeps it going', (tester) async {
    final g = await gate();
    g.pointerDown(down());
    g.claimLongPress();
    g.pointerMove(
      PointerMoveEvent(
        pointer: 1,
        position: at + const Offset(0, kTouchSlop - 1),
      ),
    );
    await tester.pump(hold);
    expect(calls, [(from: 0.0, ms: 600), stop, heavy]);
    g.dispose();
  }, variant: phones);

  testWidgets('a screen whose pressure varies gets no ramp for holding on', (
    tester,
  ) async {
    final g = await gate();
    // An earlier touch showed that this screen's pressure varies.
    g.pointerDown(down(pressure: 0.2));
    g.pointerMove(
      const PointerMoveEvent(
        pointer: 1,
        position: at,
        pressure: 0.4,
        pressureMin: 0,
      ),
    );
    g.pointerUp(const PointerUpEvent(pointer: 1, position: at));
    g.pointerDown(down(pressure: 0.3));
    expect(g.claimLongPress(), isTrue);
    await tester.pump(const Duration(seconds: 3));
    expect(calls, isEmpty);
    expect(peeks, isEmpty);
    g.dispose();
  }, variant: phones);

  testWidgets('a mouse holds on for nothing and feels nothing', (tester) async {
    // Phones and Windows; macOS lets a click held on peek (firm_press_test).
    PlatformInfos.debugOperatingSystem = 'android';
    addTearDown(() => PlatformInfos.debugOperatingSystem = null);
    final g = await gate();
    g.pointerDown(
      const PointerDownEvent(
        pointer: 1,
        position: at,
        kind: PointerDeviceKind.mouse,
      ),
    );
    g.claimLongPress();
    await tester.pump(const Duration(seconds: 2));
    expect(calls, isEmpty);
    g.dispose();
  }, variant: phones);
}
