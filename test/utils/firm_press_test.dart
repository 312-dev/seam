// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:fluffychat/utils/firm_press.dart';
import 'package:fluffychat/utils/haptics.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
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
        .setMockMethodCallHandler(
          const MethodChannel(FirmPress.channelName),
          (call) async {
            calls.add(call);
            return call.method == 'isDeepPressSupported'
                ? channelSupported
                : null;
          },
        );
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
    }) => PointerDownEvent(
      pointer: pointer,
      position: at,
      kind: kind,
      timeStamp: timeStamp,
    );

    testWidgets('a deep press near a finger that is down peeks, once', (
      tester,
    ) async {
      final g = gate()..pointerDown(down(const Offset(100, 200)));
      await deepPress(104, 203);
      await deepPress(104, 203);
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
      expect(other, [2]);
      expect(peeks, isEmpty);
      near.dispose();
      far.dispose();
    });

    testWidgets('ignores a deep press far from every finger', (tester) async {
      final g = gate()..pointerDown(down(const Offset(100, 200)));
      await deepPress(100 + FirmPress.maxDistance + 10, 200);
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
      expect(peeks, isEmpty);
      await deepPress(100, 200, t: 5100);
      expect(peeks, hasLength(1));
      g.dispose();
    });

    testWidgets('a mouse is never a firm press', (tester) async {
      final g = gate()
        ..pointerDown(down(const Offset(100, 200), kind: PointerDeviceKind.mouse));
      await deepPress(100, 200);
      expect(peeks, isEmpty);
      g.dispose();
    });

    testWidgets('a disabled gate ignores a deep press and lets a long press '
        'through', (tester) async {
      enabled = false;
      final g = gate()..pointerDown(down(const Offset(100, 200)));
      await deepPress(100, 200);
      expect(peeks, isEmpty);
      expect(g.claimLongPress(), isTrue);
      g.dispose();
    });

    testWidgets('a firm press first takes the long press away', (
      tester,
    ) async {
      final g = gate()..pointerDown(down(const Offset(100, 200)));
      await deepPress(100, 200);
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

    testWidgets('a long press first takes the firm press away', (
      tester,
    ) async {
      final g = gate()..pointerDown(down(const Offset(100, 200)));
      expect(g.claimLongPress(), isTrue);
      await deepPress(100, 200);
      expect(peeks, isEmpty);
      expect(g.firmFired, isFalse);
      g.dispose();
    });

    testWidgets('where deep press is supported, holding on peeks nothing', (
      tester,
    ) async {
      final g = gate()..pointerDown(down(const Offset(100, 200)));
      expect(g.claimLongPress(), isTrue);
      await tester.pump(const Duration(seconds: 3));
      expect(peeks, isEmpty);
      g.dispose();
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
        await tester.pump(FirmPressGate.extendedHold - const Duration(milliseconds: 1));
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

      testWidgets('a mouse holds on for nothing', (tester) async {
        final g = gate(on: plain)
          ..pointerDown(
            down(const Offset(100, 200), kind: PointerDeviceKind.mouse),
          );
        expect(g.claimLongPress(), isTrue);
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
