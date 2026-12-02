// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

// ignore_for_file: depend_on_referenced_packages

import 'package:fluffychat/pages/chat_list/chat_list_item.dart';
import 'package:fluffychat/pages/chat_list/chat_list_selection.dart';
import 'package:fluffychat/widgets/firm_press_circle.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import 'chat_list_fakes.dart';

/// The press circle of a chat list row (and of a pin), which is the only
/// press effect there on touch: 18 dp at the finger on touch-down, spread
/// and faded within about 300 ms by a tap, grown towards the peek by a firm
/// press, and faded by a scroll or an ordinary long press. The figures are
/// spelled out here rather than read from the code under test: arming at
/// 170 of 255 (the firm curve's sample at 150 ms), held at 190 opening 864
/// ms after arming, a scroll ending the press 36 from where it went down,
/// and 16% of the primary colour.
void main() {
  late FakeChatListClient client;
  late List<MethodCall> platformCalls;
  late GoRouter router;

  final card = find.byKey(const ValueKey('chat-peek-card'));
  const longPress = 'HapticFeedback.vibrate:null';

  setUp(() async {
    client = await setUpFakeChatList('firm press circle test');
    addFakeChat(
      client,
      '!imsg:x',
      'Harrison Young',
      partner: '@imessage_harrison:x',
      lastMessageTime: DateTime(2026, 1, 5),
    ).setMessages(['Are we still on?'], partner: '@imessage_harrison:x');
    addFakeChat(
        client,
        '!pin:x',
        'Bea',
        partner: '@bea:x',
        lastMessageTime: DateTime(2026, 1, 3),
      )
      ..pin(0.5)
      ..setMessages(['Hi Bea'], partner: '@bea:x');
    addFakeChat(
      client,
      '!grp:x',
      'Squad Goals',
      lastMessageTime: DateTime(2026, 1, 2),
    );
  });

  tearDown(() => tearDownFakeChatList(client));

  Future<void> pump(WidgetTester tester, {Brightness? brightness}) async {
    await setUpFirmPress(tester);
    platformCalls = [];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        platformCalls.add(call);
        return null;
      },
    );
    router = await pumpFakeChatList(tester, client, brightness: brightness);
  }

  List<String> haptics() => [
    for (final call in platformCalls)
      if (call.method.startsWith('HapticFeedback.'))
        '${call.method}:${call.arguments}',
  ];

  /// The circle of the row that shows [name].
  Finder rowCircle(String name) => find.descendant(
    of: find
        .ancestor(
          of: find.text(name, skipOffstage: false),
          matching: find.byType(ChatListItem, skipOffstage: false),
        )
        .first,
    matching: find.byType(FirmPressCircle, skipOffstage: false),
    skipOffstage: false,
  );

  /// The circle of the pin named [name] (the pinned row has no tiles).
  Finder pinCircle(String name) => find
      .ancestor(
        of: find.text(name, skipOffstage: false),
        matching: find.byType(FirmPressCircle, skipOffstage: false),
      )
      .first;

  FirmPressCircleState circle(WidgetTester tester, Finder finder) =>
      tester.state<FirmPressCircleState>(finder);

  /// The radius the circle is drawn with now.
  double radius(WidgetTester tester, Finder finder) {
    final state = circle(tester, finder);
    return state.progress *
        FirmPressCirclePainter.farCorner(state.center, tester.getSize(finder));
  }

  /// The ink Material draws for the area of [finder]'s circle that shows
  /// a colour: highlights and splashes that are not transparent.
  List<InkFeature> visibleInk(WidgetTester tester, Finder finder) {
    // A row's ink well is inside its circle, a pin's around it.
    final inside = find.descendant(of: finder, matching: find.byType(InkWell));
    final material = Material.of(
      tester.element(
        inside.evaluate().isNotEmpty
            ? inside.first
            : find.ancestor(of: finder, matching: find.byType(InkWell)).first,
      ),
    );
    // ignore: avoid_dynamic_calls
    final features = (material as dynamic).debugInkFeatures as List?;
    return [
      for (final feature in features ?? const [])
        if (feature is InkHighlight
            ? feature.color.a > 0
            : feature is InkSplash || feature is InkRipple
            ? feature.color.a > 0
            : feature is InkSparkle)
          feature as InkFeature,
    ];
  }

  /// Whether anything of the circle shows.
  bool shows(WidgetTester tester, Finder finder) {
    final state = circle(tester, finder);
    return state.still || (state.progress > 0 && state.opacity > 0);
  }

  group('on a row', () {
    final row = rowCircle('Harrison Young');

    PressingFinger fingerOn(WidgetTester tester) =>
        PressingFinger(tester, tester.getCenter(find.text('Harrison Young')));

    testWidgets('a touch shows an 18 dp circle at the finger at once', (
      tester,
    ) async {
      await pump(tester);
      final at = tester.getCenter(find.text('Harrison Young'));
      final gesture = await tester.startGesture(at);
      await tester.pump();
      expect(
        circle(tester, row).center,
        tester.firstRenderObject<RenderBox>(row).globalToLocal(at),
      );
      expect(radius(tester, row), closeTo(18, 0.5));
      expect(circle(tester, row).opacity, 1);
      await tester.pump(const Duration(milliseconds: 100));
      expect(radius(tester, row), closeTo(18, 0.5));
      await gesture.up();
      await tester.pumpAndSettle();
      await finishFakeChatList(tester, client);
    });

    testWidgets('a tap spreads it to the far corner and fades it within '
        'about 300 ms, and opens the chat', (tester) async {
      await pump(tester);
      final gesture = await tester.startGesture(
        tester.getCenter(find.text('Harrison Young')),
      );
      await tester.pump(const Duration(milliseconds: 60));
      await gesture.up();
      await tester.pump();
      final far = FirmPressCirclePainter.farCorner(
        circle(tester, row).center,
        tester.getSize(row),
      );
      await tester.pump(const Duration(milliseconds: 100));
      expect(radius(tester, row), inExclusiveRange(18, far));
      expect(circle(tester, row).opacity, inExclusiveRange(0, 1));
      await tester.pump(const Duration(milliseconds: 150));
      expect(radius(tester, row), closeTo(far, 1));
      await tester.pump(const Duration(milliseconds: 60));
      expect(shows(tester, row), isFalse);
      await tester.pumpAndSettle();
      expect(router.state.uri.path, '/rooms/!imsg:x');
      await finishFakeChatList(tester, client);
    });

    testWidgets('a touch draws none of Material\'s ink, a mouse keeps it', (
      tester,
    ) async {
      await pump(tester);
      final at = tester.getCenter(find.text('Harrison Young'));
      final touch = await tester.startGesture(at);
      await tester.pump(const Duration(milliseconds: 200));
      expect(visibleInk(tester, row), isEmpty);
      await touch.up();
      await tester.pump(const Duration(milliseconds: 16));
      expect(visibleInk(tester, row), isEmpty);
      await tester.pumpAndSettle();
      router.go('/rooms');
      await tester.pumpAndSettle();
      final mouse = await tester.startGesture(
        at,
        kind: PointerDeviceKind.mouse,
      );
      await tester.pump(const Duration(milliseconds: 200));
      expect(visibleInk(tester, row), isNotEmpty);
      await mouse.up();
      await tester.pumpAndSettle();
      await finishFakeChatList(tester, client);
    });

    testWidgets('a normal long press fades the circle at 500 ms, with no '
        'tick', (tester) async {
      await pump(tester);
      final finger = fingerOn(tester);
      await finger.play(normalCurve.sublist(0, 3));
      expect(radius(tester, row), closeTo(18, 0.5));
      await finger.waitUntil(499);
      expect(shows(tester, row), isTrue);
      await finger.play([normalCurve[3]]);
      await finger.waitUntil(601);
      expect(shows(tester, row), isFalse);
      await finger.play(normalCurve.sublist(4));
      await finger.waitUntil(1500);
      expect(shows(tester, row), isFalse);
      expect(find.byType(SelectedChatMark), findsOneWidget);
      expect(haptics(), [longPress]);
      await finger.lift();
      await finishFakeChatList(tester, client);
    });

    testWidgets('a scroll shows no circle', (tester) async {
      await pump(tester);
      final finger = fingerOn(tester);
      await finger.play([(0, 60)]);
      expect(shows(tester, row), isTrue);
      await finger.drag(const Offset(0, -80), pressure: 120);
      await tester.pump(const Duration(milliseconds: 101));
      expect(shows(tester, row), isFalse);
      await finger.lift();
      expect(shows(tester, row), isFalse);
      await finishFakeChatList(tester, client);
    });

    testWidgets('a scroll short of 36 keeps the circle, which lifted fades '
        'where it is rather than spreading as a tap\'s', (tester) async {
      await pump(tester);
      final finger = fingerOn(tester);
      await finger.play([(0, 60)]);
      // Past the slop, so the list scrolls, but the press may still arm.
      await finger.drag(const Offset(0, -24), pressure: 120);
      expect(shows(tester, row), isTrue);
      expect(radius(tester, row), closeTo(18, 0.5));
      await tester.sendEventToBinding(
        PointerUpEvent(pointer: finger.pointer, position: finger.position),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      expect(radius(tester, row), closeTo(18, 0.5));
      expect(circle(tester, row).opacity, inExclusiveRange(0, 1));
      await tester.pump(const Duration(milliseconds: 51));
      expect(shows(tester, row), isFalse);
      await tester.pumpAndSettle();
      expect(router.state.uri.path, '/rooms');
      await finishFakeChatList(tester, client);
    });

    testWidgets('a mouse shows no circle', (tester) async {
      await pump(tester);
      final gesture = await tester.startGesture(
        tester.getCenter(find.text('Harrison Young')),
        kind: PointerDeviceKind.mouse,
      );
      for (var i = 0; i < 12; i++) {
        await tester.pump(const Duration(milliseconds: 100));
        expect(shows(tester, row), isFalse);
      }
      await gesture.up();
      await tester.pumpAndSettle();
      await finishFakeChatList(tester, client);
    });

    testWidgets('appears on arming at the finger and grows with the '
        'progress to the far corner as the peek opens', (tester) async {
      await pump(tester);
      final finger = fingerOn(tester);
      await finger.play([(0, 60), (150, 165)]);
      // Only the touch's own small circle before arming.
      expect(radius(tester, row), closeTo(18, 0.5));
      await finger.press(300, 190);
      // Armed: centred on the finger.
      expect(
        circle(tester, row).center,
        tester.firstRenderObject<RenderBox>(row).globalToLocal(finger.position),
      );
      final far = FirmPressCirclePainter.farCorner(
        circle(tester, row).center,
        tester.getSize(row),
      );
      var last = radius(tester, row);
      // Held at 190, which opens 864 ms after arming: time alone grows it,
      // with no pointer events between these samples.
      for (var ms = 350; ms <= 1150; ms += 50) {
        await finger.waitUntil(ms);
        final now = radius(tester, row);
        expect(now, greaterThan(last), reason: 'at $ms ms');
        expect(
          now,
          closeTo(18 + (far - 18) * (ms - 300) / 864, 1),
          reason: 'at $ms ms',
        );
        expect(card, findsNothing);
        last = now;
      }
      await finger.waitUntil(1165);
      expect(radius(tester, row), closeTo(far, 1));
      await tester.pumpAndSettle();
      expect(card, findsOneWidget);
      // Handed to the card: faded out.
      expect(circle(tester, row).opacity, 0);
      await finger.lift();
      await finishFakeChatList(tester, client);
    });

    testWidgets('eased off, shrinks towards the finger as the progress '
        'drains, then is gone 150 ms later', (tester) async {
      await pump(tester);
      final finger = fingerOn(tester);
      await finger.play(easedCurve.sublist(0, 4));
      await finger.waitUntil(599);
      final before = radius(tester, row);
      expect(before, greaterThan(18));
      // 0.51 of the progress drains in about 154 ms.
      await finger.press(600, 120);
      await finger.waitUntil(660);
      final draining = radius(tester, row);
      expect(draining, inExclusiveRange(18, before));
      expect(circle(tester, row).opacity, 1);
      expect(find.byType(SelectedChatMark), findsNothing);
      // In frames, as a screen shows them.
      for (var ms = 676; ms <= 756; ms += 16) {
        await finger.waitUntil(ms);
      }
      // Drained: the long press it held back takes the touch, as before.
      expect(find.byType(SelectedChatMark), findsOneWidget);
      await tester.pump(const Duration(milliseconds: 75));
      expect(radius(tester, row), inExclusiveRange(0, 18.5));
      expect(circle(tester, row).opacity, inExclusiveRange(0, 1));
      await tester.pump(const Duration(milliseconds: 76));
      expect(shows(tester, row), isFalse);
      expect(circle(tester, row).progress, 0);
      expect(circle(tester, row).opacity, 0);
      await finger.lift();
      expect(card, findsNothing);
      await finishFakeChatList(tester, client);
    });

    for (final (name, end) in [
      ('lifted', (PressingFinger f) => f.lift()),
      ('cancelled', (PressingFinger f) => f.cancel()),
    ]) {
      testWidgets('$name before it opens, shrinks away', (tester) async {
        await pump(tester);
        final finger = fingerOn(tester);
        await finger.play(firmCurve.sublist(0, 5));
        expect(shows(tester, row), isTrue);
        await end(finger);
        expect(shows(tester, row), isFalse);
        expect(card, findsNothing);
        await finishFakeChatList(tester, client);
      });
    }

    testWidgets('armed again, grows on from its size', (tester) async {
      await pump(tester);
      final finger = fingerOn(tester);
      await finger.play([(0, 60), (150, 190)]);
      await finger.waitUntil(290);
      // Eased off: starts to shrink.
      await finger.press(300, 150);
      await finger.waitUntil(330);
      final shrunk = circle(tester, row).progress;
      expect(shrunk, greaterThan(0));
      // Pressed again before it has drained.
      await finger.press(340, 200);
      await tester.pump(const Duration(milliseconds: 16));
      expect(circle(tester, row).progress, greaterThan(shrunk * 0.9));
      var last = circle(tester, row).progress;
      for (var ms = 400; ms < 1000; ms += 100) {
        await finger.waitUntil(ms);
        expect(circle(tester, row).progress, greaterThan(last));
        last = circle(tester, row).progress;
      }
      // Open at about 997 ms.
      await finger.waitUntil(1000);
      expect(circle(tester, row).progress, closeTo(1, 0.01));
      await tester.pumpAndSettle();
      expect(card, findsOneWidget);
      await finger.lift();
      await finishFakeChatList(tester, client);
    });

    testWidgets('grows while the screen reports the pressure every frame, '
        'as a phone does', (tester) async {
      await pump(tester);
      final finger = fingerOn(tester);
      await finger.play([(0, 60), (150, 165), (300, 190)]);
      final armed = radius(tester, row);
      // A move before every 16 ms frame, the pressure jittering by one
      // either way, as a phone reports it as fast as it draws: one event,
      // then one frame.
      for (var ms = 316; ms <= 700; ms += 16) {
        await tester.sendEventToBinding(
          PointerMoveEvent(
            pointer: finger.pointer,
            position: finger.position,
            timeStamp: Duration(milliseconds: ms),
            pressure: (ms % 32 == 0 ? 191 : 189) / 255,
            pressureMin: 0,
          ),
        );
        await tester.pump(const Duration(milliseconds: 16));
      }
      final far = FirmPressCirclePainter.farCorner(
        circle(tester, row).center,
        tester.getSize(row),
      );
      // About 400 ms of the 864 at 190.
      expect(radius(tester, row), greaterThan(armed + (far - 18) * 0.4));
      await finger.lift();
      await finishFakeChatList(tester, client);
    });

    testWidgets('is clipped to the row\'s rounded rectangle', (tester) async {
      await pump(tester);
      final finger = fingerOn(tester);
      await finger.play(firmCurve.sublist(0, 5));
      final size = tester.getSize(row);
      final state = circle(tester, row);
      final r = radius(tester, row);
      // Wider than the row is tall, so only the clip keeps it in.
      expect(r, greaterThan(size.height));
      expect(
        tester.renderObject(
          find.descendant(
            of: row,
            matching: find.byKey(const ValueKey('firm-press-circle')),
          ),
        ),
        paints
          ..clipPath(
            pathMatcher: isA<Path>()
                .having(
                  (path) => path.getBounds(),
                  'bounds',
                  Offset.zero & size,
                )
                // Rounded: a corner pixel lies outside.
                .having(
                  (path) => path.contains(const Offset(1, 1)),
                  'corner',
                  false,
                ),
          )
          ..circle(x: state.center.dx, y: state.center.dy, radius: r),
      );
      await finger.lift();
      await finishFakeChatList(tester, client);
    });

    testWidgets('with animations off, a still tint while armed and nothing '
        'else', (tester) async {
      tester.platformDispatcher.accessibilityFeaturesTestValue =
          const FakeAccessibilityFeatures(disableAnimations: true);
      addTearDown(
        tester.platformDispatcher.clearAccessibilityFeaturesTestValue,
      );
      await pump(tester);
      final finger = fingerOn(tester);
      await finger.play([(0, 60), (150, 165)]);
      expect(shows(tester, row), isFalse);
      await finger.press(300, 190);
      for (final ms in [300, 450, 599]) {
        await finger.waitUntil(ms);
        expect(circle(tester, row).still, isTrue);
        expect(circle(tester, row).progress, 0);
        expect(circle(tester, row).opacity, 0);
      }
      expect(
        tester.renderObject(
          find.descendant(
            of: row,
            matching: find.byKey(const ValueKey('firm-press-circle')),
          ),
        ),
        paints..rect(rect: Offset.zero & tester.getSize(row)),
      );
      await finger.press(600, 120);
      // Still armed while the progress drains, about 104 ms.
      expect(circle(tester, row).still, isTrue);
      await finger.waitUntil(725);
      expect(shows(tester, row), isFalse);
      await finger.lift();
      await finishFakeChatList(tester, client);
    });
  });

  group('the colour', () {
    for (final brightness in Brightness.values) {
      testWidgets('is 16% of the primary colour, ${brightness.name}', (
        tester,
      ) async {
        await pump(tester, brightness: brightness);
        final row = rowCircle('Harrison Young');
        final finger = PressingFinger(
          tester,
          tester.getCenter(find.text('Harrison Young')),
        );
        await finger.play(firmCurve.sublist(0, 4));
        final primary = Theme.of(tester.element(row)).colorScheme.primary;
        final state = circle(tester, row);
        expect(
          tester.renderObject(
            find.descendant(
              of: row,
              matching: find.byKey(const ValueKey('firm-press-circle')),
            ),
          ),
          paints
            ..rect(
              color: primary.withValues(alpha: 0.16 * 0.4 * state.progress),
            )
            ..circle(color: primary.withValues(alpha: 0.16)),
        );
        await finger.lift();
        await finishFakeChatList(tester, client);
      });
    }
  });

  testWidgets('with animations off, a tap flashes the tint and grows '
      'nothing', (tester) async {
    tester.platformDispatcher.accessibilityFeaturesTestValue =
        const FakeAccessibilityFeatures(disableAnimations: true);
    addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
    await pump(tester);
    final row = rowCircle('Harrison Young');
    final gesture = await tester.startGesture(
      tester.getCenter(find.text('Harrison Young')),
    );
    await tester.pump(const Duration(milliseconds: 60));
    expect(shows(tester, row), isFalse);
    await gesture.up();
    await tester.pump();
    expect(circle(tester, row).still, isTrue);
    expect(circle(tester, row).progress, 0);
    await tester.pump(const Duration(milliseconds: 101));
    expect(circle(tester, row).still, isFalse);
    await tester.pumpAndSettle();
    await finishFakeChatList(tester, client);
  });

  group('on a pin', () {
    final pin = pinCircle('Bea');

    PressingFinger fingerOn(WidgetTester tester) =>
        PressingFinger(tester, tester.getCenter(find.text('Bea')));

    testWidgets('a hold fades the circle', (tester) async {
      await pump(tester);
      final finger = fingerOn(tester);
      await finger.play(normalCurve.sublist(0, 2));
      expect(radius(tester, pin), closeTo(18, 0.5));
      await finger.play(normalCurve.sublist(2));
      await finger.waitUntil(1000);
      expect(shows(tester, pin), isFalse);
      await finger.lift();
      await finishFakeChatList(tester, client);
    });

    testWidgets('grows to the far corner as the peek opens, clipped to the '
        'pin', (tester) async {
      await pump(tester);
      final finger = fingerOn(tester);
      await finger.play([(0, 60), (150, 165), (300, 190)]);
      final size = tester.getSize(pin);
      final far = FirmPressCirclePainter.farCorner(
        circle(tester, pin).center,
        size,
      );
      await finger.waitUntil(600);
      // Held at 190 from 300 ms, which opens 864 ms after arming.
      expect(radius(tester, pin), closeTo(18 + (far - 18) * 300 / 864, 1));
      final state = circle(tester, pin);
      expect(
        tester.renderObject(
          find.descendant(
            of: pin,
            matching: find.byKey(const ValueKey('firm-press-circle')),
          ),
        ),
        paints
          ..clipPath(
            pathMatcher: isA<Path>()
                .having(
                  (path) => path.getBounds(),
                  'bounds',
                  Offset.zero & size,
                )
                .having(
                  (path) => path.contains(const Offset(1, 1)),
                  'corner',
                  false,
                ),
          )
          ..circle(
            x: state.center.dx,
            y: state.center.dy,
            radius: radius(tester, pin),
          ),
      );
      await finger.waitUntil(1165);
      expect(radius(tester, pin), closeTo(far, 1));
      await tester.pumpAndSettle();
      expect(card, findsOneWidget);
      await finger.lift();
      await finishFakeChatList(tester, client);
    });

    testWidgets('a touch draws none of Material\'s ink, and a tap spreads '
        'and fades the circle', (tester) async {
      await pump(tester);
      final gesture = await tester.startGesture(
        tester.getCenter(find.text('Bea')),
      );
      await tester.pump(const Duration(milliseconds: 200));
      expect(radius(tester, pin), closeTo(18, 0.5));
      expect(visibleInk(tester, pin), isEmpty);
      await gesture.up();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      expect(visibleInk(tester, pin), isEmpty);
      expect(radius(tester, pin), greaterThan(18));
      await tester.pump(const Duration(milliseconds: 210));
      expect(shows(tester, pin), isFalse);
      await tester.pumpAndSettle();
      await finishFakeChatList(tester, client);
    });

    testWidgets('eased off, is gone 150 ms after the progress drains', (
      tester,
    ) async {
      await pump(tester);
      final finger = fingerOn(tester);
      await finger.play(easedCurve.sublist(0, 4));
      expect(shows(tester, pin), isTrue);
      // Drained at about 754 ms.
      await finger.press(600, 120);
      await finger.waitUntil(745);
      expect(shows(tester, pin), isTrue);
      await finger.waitUntil(757);
      await tester.pump(const Duration(milliseconds: 151));
      expect(shows(tester, pin), isFalse);
      await finger.lift();
      await finishFakeChatList(tester, client);
    });
  });
}
