// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:fluffychat/utils/firm_press.dart';
import 'package:fluffychat/utils/haptics.dart';
import 'package:fluffychat/utils/platform_infos.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

/// The firm press bridge and the arbitration between a firm press and a
/// long press, with the Android channel mocked (`FirmPressBridge.kt` is the
/// other end of it).
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late List<MethodCall> calls;
  late bool channelSupported;

  setUp(() {
    calls = [];
    // The settings store is not open in a unit test.
    Haptics.instance = Haptics(enabled: () => false);
    channelSupported = true;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(const MethodChannel(FirmPress.channelName), (
          call,
        ) async {
          calls.add(call);
          return call.method == 'isDeepPressSupported'
              ? channelSupported
              : null;
        });
  });

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel(FirmPress.channelName),
          null,
        );
  });

  /// What the Kotlin side sends when the classifier reports a deep press.
  Future<void> deepPress(double x, double y, {int? t}) async {
    await TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .handlePlatformMessage(
          FirmPress.channelName,
          const StandardMethodCodec().encodeMethodCall(
            MethodCall('deepPress', {'x': x, 'y': y, 't': ?t}),
          ),
          (_) {},
        );
  }

  Future<FirmPress> service({bool eligible = true}) async {
    final press = FirmPress(eligible: () => eligible);
    await press.ensureInitialized();
    return press;
  }

  group('the channel', () {
    test('asks the platform once whether deep press is supported', () async {
      final press = await service();
      await press.ensureInitialized();
      expect(press.supported, isTrue);
      expect(calls.map((c) => c.method), ['isDeepPressSupported']);
    });

    test('is unsupported when the platform says so', () async {
      channelSupported = false;
      expect((await service()).supported, isFalse);
    });

    test('is unsupported when nothing answers the channel', () async {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(
            const MethodChannel(FirmPress.channelName),
            null,
          );
      expect((await service()).supported, isFalse);
    });

    test('is not asked off Android', () async {
      final press = await service(eligible: false);
      expect(press.supported, isFalse);
      expect(calls, isEmpty);
    });
  });

  group('a gate', () {
    late FirmPress press;
    late List<(int, Offset, bool)> peeks;
    late bool enabled;

    /// Lets an armed touch, whose finger has just gone down on the test
    /// clock, be held until it peeks.
    Future<void> hold(WidgetTester tester) =>
        tester.pump(const Duration(milliseconds: 900));

    FirmPressGate gate({FirmPress? on}) => FirmPressGate(
      service: on ?? press,
      enabled: () => enabled,
      onPeek: (pointer, position, {required afterLongPress}) =>
          peeks.add((pointer, position, afterLongPress)),
    );

    setUp(() async {
      press = await service();
      peeks = [];
      enabled = true;
    });

    PointerDownEvent down(
      Offset at, {
      int pointer = 1,
      PointerDeviceKind kind = PointerDeviceKind.touch,
      Duration timeStamp = Duration.zero,
      double pressure = 1,
    }) => PointerDownEvent(
      pointer: pointer,
      position: at,
      kind: kind,
      timeStamp: timeStamp,
      pressure: pressure,
      pressureMin: 0,
    );

    PointerMoveEvent move(
      Offset at, {
      required double pressure,
      int ms = 0,
      int pointer = 1,
    }) => PointerMoveEvent(
      pointer: pointer,
      position: at,
      timeStamp: Duration(milliseconds: ms),
      pressure: pressure,
      pressureMin: 0,
    );

    testWidgets('a deep press near a finger that is down peeks, once', (
      tester,
    ) async {
      final g = gate()..pointerDown(down(const Offset(100, 200)));
      await deepPress(104, 203);
      await deepPress(104, 203);
      await tester.pump(const Duration(milliseconds: 899));
      expect(peeks, isEmpty);
      expect(g.firmFired, isFalse);
      await tester.pump(const Duration(milliseconds: 1));
      await tester.pump(const Duration(seconds: 2));
      expect(peeks, [(1, const Offset(100, 200), false)]);
      expect(g.firmFired, isTrue);
      g.dispose();
    });

    testWidgets('hands on the finger\'s latest position', (tester) async {
      final g = gate()..pointerDown(down(const Offset(100, 200)));
      g.pointerMove(
        const PointerMoveEvent(pointer: 1, position: Offset(110, 205)),
      );
      await deepPress(110, 205);
      await hold(tester);
      expect(peeks.single.$2, const Offset(110, 205));
      g.dispose();
    });

    testWidgets('goes to the nearest of two gates', (tester) async {
      final other = <int>[];
      final far = FirmPressGate(
        service: press,
        enabled: () => true,
        onPeek: (pointer, position, {required afterLongPress}) =>
            other.add(pointer),
      )..pointerDown(down(const Offset(300, 600), pointer: 2));
      final near = gate()..pointerDown(down(const Offset(100, 200)));
      await deepPress(298, 598);
      await hold(tester);
      expect(other, [2]);
      expect(peeks, isEmpty);
      near.dispose();
      far.dispose();
    });

    testWidgets('ignores a deep press far from every finger', (tester) async {
      final g = gate()..pointerDown(down(const Offset(100, 200)));
      await deepPress(100 + FirmPress.maxDistance + 10, 200);
      await hold(tester);
      expect(peeks, isEmpty);
      expect(g.firmFired, isFalse);
      g.dispose();
    });

    testWidgets('ignores a deep press once the finger is up', (tester) async {
      final g = gate()..pointerDown(down(const Offset(100, 200)));
      g.pointerUp(const PointerUpEvent(pointer: 1, position: Offset(100, 200)));
      await deepPress(100, 200);
      expect(peeks, isEmpty);
      g.dispose();
    });

    testWidgets('ignores a deep press from before the finger went down', (
      tester,
    ) async {
      final g = gate()
        ..pointerDown(
          down(const Offset(100, 200), timeStamp: const Duration(seconds: 5)),
        );
      await deepPress(100, 200, t: 4000);
      await tester.pump(const Duration(milliseconds: 450));
      expect(g.claimLongPress(), isTrue);
      g.pointerUp(const PointerUpEvent(pointer: 1));
      g.pointerDown(
        down(const Offset(100, 200), timeStamp: const Duration(seconds: 6)),
      );
      await deepPress(100, 200, t: 6100);
      await hold(tester);
      expect(peeks, hasLength(1));
      g.dispose();
    });

    testWidgets('a mouse is never a firm press', (tester) async {
      // On macOS too, where a mouse held on after a long press peeks.
      PlatformInfos.debugOperatingSystem = 'macos';
      addTearDown(() => PlatformInfos.debugOperatingSystem = null);
      final g = gate()
        ..pointerDown(
          down(const Offset(100, 200), kind: PointerDeviceKind.mouse),
        );
      await deepPress(100, 200);
      await hold(tester);
      expect(peeks, isEmpty);
      g.dispose();
    });

    testWidgets('a disabled gate ignores a deep press and lets a long press '
        'through', (tester) async {
      enabled = false;
      final g = gate()..pointerDown(down(const Offset(100, 200)));
      await deepPress(100, 200);
      await tester.pump(const Duration(milliseconds: 450));
      expect(g.claimLongPress(), isTrue);
      expect(peeks, isEmpty);
      g.dispose();
    });

    testWidgets('a firm press first takes the long press away', (tester) async {
      final g = gate()..pointerDown(down(const Offset(100, 200)));
      await deepPress(100, 200);
      await hold(tester);
      expect(g.claimLongPress(), isFalse);
      // Lifting the finger keeps it, so the tap that follows is dropped too.
      g.pointerUp(const PointerUpEvent(pointer: 1, position: Offset(100, 200)));
      expect(g.firmFired, isTrue);
      // The next touch starts clean.
      g.pointerDown(down(const Offset(100, 200)));
      expect(g.firmFired, isFalse);
      expect(g.claimLongPress(), isTrue);
      g.dispose();
    });

    testWidgets('a long press first takes the firm press away', (tester) async {
      final g = gate()..pointerDown(down(const Offset(100, 200)));
      expect(g.claimLongPress(), isTrue);
      await deepPress(100, 200);
      // Short of the 600 ms the fallback takes.
      await tester.pump(const Duration(milliseconds: 599));
      expect(peeks, isEmpty);
      expect(g.firmFired, isFalse);
      g.dispose();
    });

    testWidgets('where pressure is known to vary, holding on peeks nothing', (
      tester,
    ) async {
      // Another touch showed that this screen reports varying pressures.
      final g = gate()
        ..pointerDown(down(const Offset(100, 200), pressure: 0.2))
        ..pointerMove(move(const Offset(100, 200), pressure: 0.4));
      g.pointerUp(const PointerUpEvent(pointer: 1, position: Offset(100, 200)));
      g.pointerDown(down(const Offset(100, 200), pressure: 0.3));
      expect(g.claimLongPress(), isTrue);
      await tester.pump(const Duration(seconds: 3));
      expect(peeks, isEmpty);
      g.dispose();
    });

    testWidgets('where pressure is not known to vary, deep press support does '
        'not stop the long press being held on for a peek', (tester) async {
      final g = gate()..pointerDown(down(const Offset(100, 200)));
      expect(g.claimLongPress(), isTrue);
      await tester.pump(FirmPressGate.extendedHold);
      expect(peeks, [(1, const Offset(100, 200), true)]);
      g.dispose();
    });

    group('pressure', () {
      const at = Offset(100, 200);

      /// Plays [samples], (time in ms, pressure), as one touch: the first
      /// is the finger going down, the rest moves in place.
      FirmPressGate touch(List<(int, double)> samples, {Offset? movedTo}) {
        final g = gate();
        g.pointerDown(
          down(
            at,
            pressure: samples.first.$2,
            timeStamp: Duration(milliseconds: samples.first.$1),
          ),
        );
        for (final (ms, pressure) in samples.skip(1)) {
          g.pointerMove(move(movedTo ?? at, pressure: pressure, ms: ms));
        }
        return g;
      }

      testWidgets('a normal long press, which peaks after 0.65 s, never '
          'peeks', (tester) async {
        final g = touch([(0, 0.3), (150, 0.51), (300, 0.62), (650, 0.70)]);
        await hold(tester);
        expect(g.firmFired, isFalse);
        expect(peeks, isEmpty);
        g.dispose();
      });

      testWidgets('a firm press peeks once its pressure has been '
          'held, once', (tester) async {
        final g = touch([(0, 0.4), (150, 0.62), (300, 0.75), (350, 0.8)]);
        expect(peeks, isEmpty);
        await hold(tester);
        expect(peeks, [(1, at, false)]);
        expect(g.firmFired, isTrue);
        // It took the touch from the long press.
        expect(g.claimLongPress(), isFalse);
        g.dispose();
      });

      testWidgets('the threshold is 170 of 255', (tester) async {
        final g = touch([(0, 0.4), (100, 169 / 255), (200, 171 / 255)]);
        // 171 opens 1.22 s after arming.
        await tester.pump(const Duration(milliseconds: 1230));
        expect(peeks, hasLength(1));
        expect(peeks.single.$3, isFalse);
        g.dispose();
      });

      testWidgets('pressure that rises only after 400 ms does not count', (
        tester,
      ) async {
        final g = touch([(0, 0.3), (300, 0.5), (450, 0.9), (500, 0.95)]);
        await hold(tester);
        expect(peeks, isEmpty);
        g.dispose();
      });

      testWidgets('a finger that moves 36 away does not peek, even back', (
        tester,
      ) async {
        final g = touch([
          (0, 0.4),
          (100, 0.5),
        ], movedTo: at + const Offset(41, 0));
        g.pointerMove(move(at + const Offset(41, 0), pressure: 0.9, ms: 200));
        g.pointerMove(move(at, pressure: 0.95, ms: 250));
        await hold(tester);
        expect(peeks, isEmpty);
        g.dispose();
      });

      testWidgets('a screen that reports one fixed pressure never peeks', (
        tester,
      ) async {
        final g = touch([(0, 1), (100, 1), (200, 1)]);
        await hold(tester);
        expect(peeks, isEmpty);
        g.dispose();
      });

      testWidgets('a screen that reports no pressure range never peeks', (
        tester,
      ) async {
        final g = gate()
          ..pointerDown(
            const PointerDownEvent(
              pointer: 1,
              position: at,
              pressure: 0.2,
              pressureMin: 0,
              pressureMax: 0,
            ),
          )
          ..pointerMove(
            const PointerMoveEvent(
              pointer: 1,
              position: at,
              pressure: 0.9,
              pressureMin: 0,
              pressureMax: 0,
              timeStamp: Duration(milliseconds: 100),
            ),
          );
        await hold(tester);
        expect(peeks, isEmpty);
        g.dispose();
      });

      testWidgets('maps the pressure through the screen\'s own range', (
        tester,
      ) async {
        final g = gate()
          ..pointerDown(
            const PointerDownEvent(
              pointer: 1,
              position: at,
              pressure: 40,
              pressureMin: 0,
              pressureMax: 255,
            ),
          )
          ..pointerMove(
            const PointerMoveEvent(
              pointer: 1,
              position: at,
              pressure: 160,
              pressureMin: 0,
              pressureMax: 255,
              timeStamp: Duration(milliseconds: 100),
            ),
          );
        expect(g.armed, isFalse);
        g.pointerMove(
          const PointerMoveEvent(
            pointer: 1,
            position: at,
            pressure: 190,
            pressureMin: 0,
            pressureMax: 255,
            timeStamp: Duration(milliseconds: 200),
          ),
        );
        expect(g.armed, isTrue);
        await hold(tester);
        expect(peeks, hasLength(1));
        g.dispose();
      });

      testWidgets('a long press first keeps the touch from a later rise', (
        tester,
      ) async {
        final g = touch([(0, 0.3), (100, 0.4)]);
        expect(g.claimLongPress(), isTrue);
        g.pointerMove(move(at, pressure: 0.9, ms: 300));
        await hold(tester);
        expect(peeks, isEmpty);
        g.dispose();
      });

      testWidgets('a disabled gate ignores pressure', (tester) async {
        enabled = false;
        final g = touch([(0, 0.3), (100, 0.9)]);
        await hold(tester);
        expect(peeks, isEmpty);
        g.dispose();
      });

      testWidgets('an event past the progress\'s end peeks without waiting '
          'for the timer', (tester) async {
        // 204 of 255 from 150 ms opens about 623 ms later.
        final g = touch([(0, 0.3), (150, 0.8), (765, 0.8)]);
        expect(peeks, isEmpty);
        g.pointerMove(move(at, pressure: 0.8, ms: 780));
        expect(peeks, hasLength(1));
        g.dispose();
      });

      testWidgets('160 of 255 still raises an armed touch, less drains it '
          'until it is let go', (tester) async {
        final g = touch([(0, 0.3), (150, 0.8), (300, 160 / 255)]);
        expect(g.armed, isTrue);
        expect(g.rate, greaterThan(0));
        g.pointerMove(move(at, pressure: 159 / 255, ms: 350));
        expect(g.armed, isTrue);
        expect(g.rate, lessThan(0));
        await hold(tester);
        expect(g.armed, isFalse);
        expect(peeks, isEmpty);
        g.dispose();
      });

      testWidgets('a long press of an armed touch waits for its release, and '
          'runs once', (tester) async {
        var pressed = 0;
        final g = touch([(0, 0.3), (150, 0.8)]);
        expect(g.claimLongPress(() => pressed++), isFalse);
        expect(pressed, 0);
        // Eased off at 600 ms, with 0.72 of the progress to drain.
        g.pointerMove(move(at, pressure: 0.3, ms: 600));
        await tester.pump(const Duration(milliseconds: 210));
        expect(pressed, 0);
        await tester.pump(const Duration(milliseconds: 10));
        expect(pressed, 1);
        g.pointerUp(const PointerUpEvent(pointer: 1, position: at));
        await hold(tester);
        expect(pressed, 1);
        expect(peeks, isEmpty);
        g.dispose();
      });

      testWidgets('a long press that waited is dropped once it peeks', (
        tester,
      ) async {
        var pressed = 0;
        final g = touch([(0, 0.3), (150, 0.8)]);
        g.claimLongPress(() => pressed++);
        await hold(tester);
        expect(peeks, [(1, at, false)]);
        g.pointerMove(move(at, pressure: 0.3, ms: 950));
        g.pointerUp(const PointerUpEvent(pointer: 1, position: at));
        expect(pressed, 0);
        g.dispose();
      });

      testWidgets('a gate that becomes disabled gives the touch to the long '
          'press', (tester) async {
        var pressed = 0;
        final g = touch([(0, 0.3), (150, 0.8)]);
        g.claimLongPress(() => pressed++);
        enabled = false;
        await hold(tester);
        expect(peeks, isEmpty);
        expect(pressed, 1);
        g.dispose();
      });

      testWidgets('a touch that begins beside another finger\'s does not arm', (
        tester,
      ) async {
        final first = gate()
          ..pointerDown(down(const Offset(100, 600), pointer: 2));
        final g = touch([(0, 0.3), (150, 0.8)]);
        expect(g.armed, isFalse);
        g.dispose();
        first.dispose();
      });

      testWidgets('a second finger on the same widget does not arm, and '
          'leaves the first its long press', (tester) async {
        var pressed = 0;
        final g = touch([(0, 0.3), (150, 0.8)]);
        g.claimLongPress(() => pressed++);
        g.pointerDown(down(at, pointer: 2, pressure: 0.3));
        expect(pressed, 1);
        g.pointerMove(move(at, pointer: 2, pressure: 0.9, ms: 100));
        expect(g.armed, isFalse);
        await hold(tester);
        expect(peeks, isEmpty);
        g.dispose();
      });

      testWidgets('169 of 255 does not arm, 170 does', (tester) async {
        final light = touch([(0, 0.3), (200, 169 / 255)]);
        expect(light.armed, isFalse);
        light.dispose();
        final firm = touch([(0, 0.3), (200, 170 / 255)]);
        expect(firm.armed, isTrue);
        firm.dispose();
      });

      testWidgets('at 218 of 255 it opens 450 ms after arming', (tester) async {
        final g = touch([(0, 0.3), (100, 218 / 255)]);
        await tester.pump(const Duration(milliseconds: 449));
        expect(peeks, isEmpty);
        await tester.pump(const Duration(milliseconds: 2));
        expect(peeks, hasLength(1));
        g.dispose();
      });

      testWidgets('at 171 of 255 it opens about 1217 ms after arming', (
        tester,
      ) async {
        final g = touch([(0, 0.3), (100, 171 / 255)]);
        await tester.pump(const Duration(milliseconds: 1210));
        expect(peeks, isEmpty);
        await tester.pump(const Duration(milliseconds: 15));
        expect(peeks, hasLength(1));
        g.dispose();
      });

      testWidgets('below 160 of 255 the progress drains, and a long press '
          'that waited runs once it is empty', (tester) async {
        var pressed = 0;
        // Half way at 325 ms, after 225 ms at 218.
        final g = touch([(0, 0.3), (100, 218 / 255), (325, 0.5)]);
        expect(g.claimLongPress(() => pressed++), isFalse);
        expect(g.progress, closeTo(0.5, 0.01));
        // It drains in 0.3 s from full, so 150 ms from half.
        await tester.pump(const Duration(milliseconds: 149));
        expect(pressed, 0);
        expect(g.armed, isTrue);
        await tester.pump(const Duration(milliseconds: 2));
        expect(pressed, 1);
        expect(g.armed, isFalse);
        await tester.pump(const Duration(seconds: 2));
        expect(peeks, isEmpty);
        g.dispose();
      });

      testWidgets('pressed again while draining, it rises on from what is '
          'left', (tester) async {
        final g = touch([
          (0, 0.3),
          (100, 218 / 255),
          (325, 0.5),
          (400, 218 / 255),
        ]);
        // 0.5 less 75 ms of draining.
        expect(g.progress, closeTo(0.25, 0.01));
        await tester.pump(const Duration(milliseconds: 335));
        expect(peeks, isEmpty);
        await tester.pump(const Duration(milliseconds: 5));
        expect(peeks, hasLength(1));
        g.dispose();
      });

      testWidgets('counts as the firm press that stops the hold fallback', (
        tester,
      ) async {
        final g = touch([(0, 0.4), (100, 0.8)]);
        expect(g.claimLongPress(), isFalse);
        await tester.pump(const Duration(seconds: 2));
        expect(peeks, hasLength(1));
        g.dispose();
      });
    });

    group('drift', () {
      const at = Offset(100, 200);

      /// Plays [samples], (time in ms, how far the finger has moved from
      /// [at], pressure of 255), as one touch, with [touchSlop] as the
      /// device's (a Pixel's 8 dp).
      FirmPressGate trace(
        List<(int, Offset, int)> samples, {
        double touchSlop = 8,
        Rect? area,
      }) {
        final g = FirmPressGate(
          service: press,
          enabled: () => enabled,
          touchSlop: () => touchSlop,
          area: () => area,
          onPeek: (pointer, position, {required afterLongPress}) =>
              peeks.add((pointer, position, afterLongPress)),
        );
        final (ms, moved, pressure) = samples.first;
        g.pointerDown(
          down(
            at + moved,
            pressure: pressure / 255,
            timeStamp: Duration(milliseconds: ms),
          ),
        );
        for (final (ms, moved, pressure) in samples.skip(1)) {
          g.pointerMove(move(at + moved, pressure: pressure / 255, ms: ms));
        }
        return g;
      }

      testWidgets('a finger that drifts past the slop before arming, but '
          'not 36, still arms and peeks', (tester) async {
        final g = trace([
          (0, Offset.zero, 60),
          (100, const Offset(0, -12), 140),
          (200, const Offset(0, -30), 190),
        ]);
        expect(g.barred, isFalse);
        expect(g.armed, isTrue);
        await hold(tester);
        expect(peeks, [(1, at + const Offset(0, -30), false)]);
        g.dispose();
      });

      testWidgets('an armed touch that drifts within 36 stays armed', (
        tester,
      ) async {
        final g = trace([
          (0, Offset.zero, 60),
          (150, Offset.zero, 200),
          (250, const Offset(20, -20), 205),
          (300, const Offset(25, -25), 210),
        ]);
        expect(g.armed, isTrue);
        await hold(tester);
        expect(peeks, hasLength(1));
        g.dispose();
      });

      testWidgets('past 36 an armed touch is let go, and a long press that '
          'waited takes it', (tester) async {
        var pressed = 0;
        final g = trace([(0, Offset.zero, 60), (150, Offset.zero, 200)]);
        expect(g.claimLongPress(() => pressed++), isFalse);
        g.pointerMove(move(at + const Offset(0, -37), pressure: 0.82, ms: 600));
        expect(g.armed, isFalse);
        expect(g.barred, isTrue);
        expect(pressed, 1);
        await hold(tester);
        expect(peeks, isEmpty);
        g.dispose();
      });

      testWidgets('a scroll 36 away before its pressure arrives never arms, '
          'however hard', (tester) async {
        final g = trace([
          (0, Offset.zero, 60),
          (16, const Offset(0, -12), 110),
          (32, const Offset(0, -28), 150),
          (48, const Offset(0, -44), 220),
          (64, const Offset(0, -20), 230),
        ]);
        expect(g.armed, isFalse);
        expect(g.barred, isTrue);
        await hold(tester);
        expect(peeks, isEmpty);
        g.dispose();
      });

      testWidgets('a slow scroll whose pressure stays under 170 never arms, '
          'and is followed on', (tester) async {
        final g = trace([
          (0, Offset.zero, 60),
          (100, const Offset(0, -8), 120),
          (200, const Offset(0, -16), 150),
          (300, const Offset(0, -24), 165),
          (390, const Offset(0, -32), 169),
        ]);
        expect(g.armed, isFalse);
        expect(g.barred, isFalse);
        await hold(tester);
        expect(peeks, isEmpty);
        g.dispose();
      });

      testWidgets('a finger that leaves the widget is let go, armed or not, '
          'however near', (tester) async {
        // A row 72 tall, the finger 6 under its top.
        final row = Rect.fromLTWH(0, at.dy - 6, 400, 72);
        var pressed = 0;
        final armed = trace([
          (0, Offset.zero, 60),
          (150, Offset.zero, 200),
        ], area: row);
        expect(armed.claimLongPress(() => pressed++), isFalse);
        armed.pointerMove(
          move(at + const Offset(0, -7), pressure: 0.82, ms: 600),
        );
        expect(armed.armed, isFalse);
        expect(armed.barred, isTrue);
        expect(pressed, 1);
        armed.dispose();

        final light = trace([
          (0, Offset.zero, 60),
          (100, const Offset(0, -7), 120),
          (200, const Offset(0, 0), 200),
        ], area: row);
        expect(light.barred, isTrue);
        expect(light.armed, isFalse);
        await hold(tester);
        expect(peeks, isEmpty);
        light.dispose();
      });

      testWidgets('moved is set past the device\'s slop, not before', (
        tester,
      ) async {
        final g = trace([(0, Offset.zero, 60), (50, const Offset(0, 8), 80)]);
        expect(g.moved, isFalse);
        g.pointerMove(move(at + const Offset(0, 9), pressure: 0.3, ms: 60));
        expect(g.moved, isTrue);
        g.pointerUp(const PointerUpEvent(pointer: 1, position: at));
        // It stays until the next touch.
        expect(g.moved, isTrue);
        g.pointerDown(down(at));
        expect(g.moved, isFalse);
        g.dispose();
      });

      testWidgets('holds the touch while armed and, once peeked, until the '
          'finger lifts', (tester) async {
        final g = trace([(0, Offset.zero, 60), (100, Offset.zero, 120)]);
        expect(g.holding, isFalse);
        expect(press.holding, isFalse);
        g.pointerMove(move(at, pressure: 0.85, ms: 150));
        expect(g.holding, isTrue);
        expect(press.holding, isTrue);
        await hold(tester);
        expect(peeks, hasLength(1));
        expect(g.holding, isTrue);
        g.pointerUp(const PointerUpEvent(pointer: 1, position: at));
        expect(g.holding, isFalse);
        expect(press.holding, isFalse);

        // Let go by easing off: no longer held.
        final eased = trace([(0, Offset.zero, 60), (150, Offset.zero, 200)]);
        expect(eased.holding, isTrue);
        eased.pointerMove(move(at, pressure: 0.3, ms: 160));
        await tester.pump(const Duration(milliseconds: 100));
        expect(eased.armed, isFalse);
        expect(eased.holding, isFalse);
        expect(press.holding, isFalse);
        eased.dispose();
        g.dispose();
      });
    });

    group('the lists around it', () {
      testWidgets('are held still while the touch is held, taken back from a '
          'drag that starts meanwhile, and let go after', (tester) async {
        final controller = ScrollController();
        addTearDown(controller.dispose);
        late BuildContext rowContext;
        await tester.pumpWidget(
          Directionality(
            textDirection: TextDirection.ltr,
            child: ListView(
              controller: controller,
              children: [
                for (var i = 0; i < 30; i++)
                  Builder(
                    builder: (context) {
                      if (i == 2) rowContext = context;
                      return const SizedBox(height: 72);
                    },
                  ),
              ],
            ),
          ),
        );
        final g = FirmPressGate(
          service: press,
          area: () => FirmPressGate.areaOf(rowContext),
          lists: () => FirmPressGate.listsAround(rowContext),
          onPeek: (pointer, position, {required afterLongPress}) =>
              peeks.add((pointer, position, afterLongPress)),
        );
        expect(FirmPressGate.listsAround(rowContext), [controller.position]);
        expect(
          FirmPressGate.areaOf(rowContext),
          const Rect.fromLTWH(0, 144, 800, 72),
        );
        const at = Offset(400, 180);
        g.pointerDown(down(at, pressure: 60 / 255));
        g.pointerMove(move(at, pressure: 120 / 255, ms: 100));
        g.pointerMove(move(at, pressure: 200 / 255, ms: 150));
        expect(g.holding, isTrue);
        // The list's drag starts, as the list's own recognizer starts it
        // for the finger on the row; the list forgets a drag once told it
        // was cancelled.
        Drag? drag;
        drag = controller.position.drag(
          DragStartDetails(globalPosition: at),
          () => drag = null,
        );
        expect(drag, isNotNull);
        // The router hands the gate the same event after the recognizers.
        GestureBinding.instance.pointerRouter.route(
          move(at + const Offset(0, -10), pressure: 0.8, ms: 200),
        );
        expect(drag, isNull);
        expect(controller.offset, 0);
        g.pointerUp(const PointerUpEvent(pointer: 1, position: at));
        expect(g.holding, isFalse);
        // Free to scroll again.
        controller.jumpTo(100);
        expect(controller.offset, 100);
        g.dispose();
      });
    });

    group('without deep press', () {
      late FirmPress plain;

      setUp(() async {
        channelSupported = false;
        plain = await service();
      });

      testWidgets('a long press held on for another 600 ms peeks', (
        tester,
      ) async {
        final g = gate(on: plain)..pointerDown(down(const Offset(100, 200)));
        expect(g.claimLongPress(), isTrue);
        await tester.pump(
          FirmPressGate.extendedHold - const Duration(milliseconds: 1),
        );
        expect(peeks, isEmpty);
        await tester.pump(const Duration(milliseconds: 1));
        expect(peeks, [(1, const Offset(100, 200), true)]);
        expect(g.firmFired, isTrue);
        g.dispose();
      });

      testWidgets('moving the finger or lifting it first peeks nothing', (
        tester,
      ) async {
        final g = gate(on: plain)..pointerDown(down(const Offset(100, 200)));
        g.claimLongPress();
        g.pointerMove(
          const PointerMoveEvent(pointer: 1, position: Offset(100, 260)),
        );
        await tester.pump(const Duration(seconds: 2));
        expect(peeks, isEmpty);

        g.pointerDown(down(const Offset(100, 200), pointer: 2));
        g.claimLongPress();
        g.pointerUp(
          const PointerUpEvent(pointer: 2, position: Offset(100, 200)),
        );
        await tester.pump(const Duration(seconds: 2));
        expect(peeks, isEmpty);
        g.dispose();
      });

      testWidgets('a mouse holds on for nothing off macOS', (tester) async {
        PlatformInfos.debugOperatingSystem = 'windows';
        addTearDown(() => PlatformInfos.debugOperatingSystem = null);
        final g = gate(on: plain)
          ..pointerDown(
            down(const Offset(100, 200), kind: PointerDeviceKind.mouse),
          );
        expect(g.claimLongPress(), isTrue);
        await tester.pump(const Duration(seconds: 2));
        expect(peeks, isEmpty);
        expect(g.touchInput, isFalse);
        g.dispose();
      });

      testWidgets('on macOS a mouse or trackpad click held on for another '
          '600 ms peeks, and keeps its own ink', (tester) async {
        PlatformInfos.debugOperatingSystem = 'macos';
        addTearDown(() => PlatformInfos.debugOperatingSystem = null);
        final g = gate(on: plain)
          ..pointerDown(
            down(const Offset(100, 200), kind: PointerDeviceKind.mouse),
          );
        expect(g.touchInput, isFalse);
        expect(g.touches, 0);
        expect(g.claimLongPress(), isTrue);
        await tester.pump(
          FirmPressGate.extendedHold - const Duration(milliseconds: 1),
        );
        expect(peeks, isEmpty);
        await tester.pump(const Duration(milliseconds: 1));
        expect(peeks, [(1, const Offset(100, 200), true)]);
        g.dispose();
      });

      testWidgets('on macOS a click released or moved first peeks nothing', (
        tester,
      ) async {
        PlatformInfos.debugOperatingSystem = 'macos';
        addTearDown(() => PlatformInfos.debugOperatingSystem = null);
        final g = gate(on: plain)
          ..pointerDown(
            down(const Offset(100, 200), kind: PointerDeviceKind.mouse),
          );
        g.claimLongPress();
        g.pointerUp(
          const PointerUpEvent(pointer: 1, position: Offset(100, 200)),
        );
        await tester.pump(const Duration(seconds: 2));
        g.pointerDown(
          down(
            const Offset(100, 200),
            pointer: 2,
            kind: PointerDeviceKind.mouse,
          ),
        );
        g.claimLongPress();
        g.pointerMove(
          const PointerMoveEvent(pointer: 2, position: Offset(100, 260)),
        );
        await tester.pump(const Duration(seconds: 2));
        expect(peeks, isEmpty);
        g.dispose();
      });

      testWidgets('a disabled gate holds on for nothing', (tester) async {
        enabled = false;
        final g = gate(on: plain)..pointerDown(down(const Offset(100, 200)));
        expect(g.claimLongPress(), isTrue);
        await tester.pump(const Duration(seconds: 2));
        expect(peeks, isEmpty);
        g.dispose();
      });
    });
  });
}
