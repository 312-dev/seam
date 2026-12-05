// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

// ignore_for_file: depend_on_referenced_packages

import 'package:fluffychat/pages/chat_list/chat_list_item.dart';
import 'package:fluffychat/pages/chat_list/chat_list_selection.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/widgets.dart'
    show
        Container,
        FontWeight,
        Rect,
        ReorderableList,
        RichText,
        Text,
        TextStyle,
        ValueKey;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart' show Theme;

import '../../utils/merged_contacts/fake_rooms.dart' show setMergedContacts;

import 'chat_list_fakes.dart';

void main() {
  late FakeChatListClient client;
  late Map<String, FakeChatListRoom> rooms;

  /// A one-to-one chat named [name] whose newest message is [day] days
  /// into 2026, so a higher [day] lists first.
  FakeChatListRoom chat(String name, int day, {int unread = 0}) {
    final id = '!${name.toLowerCase()}:x';
    return rooms[id] = addFakeChat(
      client,
      id,
      name,
      partner: '@${name.toLowerCase()}:x',
      notificationCount: unread,
      lastMessageTime: DateTime(2026, 1, day),
    );
  }

  setUp(() async {
    client = await setUpFakeChatList('pinned row test');
    rooms = {};
  });

  tearDown(() => tearDownFakeChatList(client));

  /// The avatars of the pinned row, which are larger than the list's.
  Finder pinnedAvatars() => find.byWidgetPredicate(
    (widget) => widget is SelectableAvatar && widget.size == 76,
  );

  /// The names of [names] in the order the pinned row shows them, left to
  /// right. Pinned chats are left out of the list below it.
  List<String> rowOrder(WidgetTester tester, List<String> names) =>
      List.of(names)..sort(
        (a, b) => tester
            .getCenter(find.text(a))
            .dx
            .compareTo(tester.getCenter(find.text(b)).dx),
      );

  /// The distance between the centres of neighbouring pins.
  double pinSlot(WidgetTester tester) {
    final centres =
        pinnedAvatars()
            .evaluate()
            .map((e) => tester.getCenter(find.byWidget(e.widget)).dx)
            .toList()
          ..sort();
    return centres[1] - centres[0];
  }

  /// Presses the pin named [name], holds it still when [hold] is set, and
  /// moves it [dx] sideways before letting go, where [dx] is in units of a
  /// 112dp slot and scaled to the slots the row has laid out.
  Future<void> drag(
    WidgetTester tester,
    String name,
    double dx, {
    bool hold = true,
    PointerDeviceKind kind = PointerDeviceKind.touch,
  }) async {
    final gesture = await tester.startGesture(
      tester.getCenter(find.text(name)),
      kind: kind,
    );
    final scaled = dx * pinSlot(tester) / 112;
    if (hold) await tester.pump(const Duration(milliseconds: 600));
    for (var i = 0; i < 10; i++) {
      await gesture.moveBy(Offset(scaled / 10, 0));
      await tester.pump(const Duration(milliseconds: 16));
    }
    await gesture.up();
    await tester.pumpAndSettle();
  }

  testWidgets('pins that fit spread evenly and stay centred', (tester) async {
    chat('Ada', 3).pin();
    chat('Bea', 2).pin();
    chat('Cy', 1);
    await pumpFakeChatList(tester, client);

    final width = tester.getSize(find.byType(ReorderableList)).width;
    final centres =
        pinnedAvatars()
            .evaluate()
            .map((e) => tester.getCenter(find.byWidget(e.widget)).dx)
            .toList()
          ..sort();
    expect(centres, [width / 4, width * 3 / 4]);
    await finishFakeChatList(tester, client);
  });

  testWidgets('pins that overflow start level with the list avatars', (
    tester,
  ) async {
    // More pins than fit in the test's 800dp wide window.
    for (var day = 30; day > 20; day--) {
      chat('Pin$day', day).pin();
    }
    chat('Bea', 2);
    await pumpFakeChatList(tester, client);

    final listAvatar = find.descendant(
      of: find.byType(ChatListItem),
      matching: find.byType(SelectableAvatar),
    );
    expect(listAvatar, findsOneWidget);
    expect(tester.getTopLeft(listAvatar).dx, 16);
    final firstPin = pinnedAvatars()
        .evaluate()
        .map((e) => tester.getTopLeft(find.byWidget(e.widget)).dx)
        .reduce((a, b) => a < b ? a : b);
    expect(firstPin, tester.getTopLeft(listAvatar).dx);
    await finishFakeChatList(tester, client);
  });

  testWidgets('the row follows the stored order, not unread state', (
    tester,
  ) async {
    chat('Ada', 3).pin(0.5);
    chat('Bea', 2).pin(0.25);
    chat('Cy', 1, unread: 2).pin(0.75);
    await pumpFakeChatList(tester, client);

    expect(rowOrder(tester, ['Ada', 'Bea', 'Cy']), ['Bea', 'Ada', 'Cy']);
    // The unread pin keeps its unread look where it stands.
    expect(find.text('hello from Cy'), findsOneWidget);
    await finishFakeChatList(tester, client);
  });

  testWidgets('pins without an order follow the ordered ones, newest first', (
    tester,
  ) async {
    chat('Ada', 5).pin();
    chat('Bea', 4).pin();
    chat('Cy', 1).pin(0.5);
    await pumpFakeChatList(tester, client);

    expect(rowOrder(tester, ['Ada', 'Bea', 'Cy']), ['Cy', 'Ada', 'Bea']);
    await finishFakeChatList(tester, client);
  });

  testWidgets('a drop stores the midpoint of the new neighbours', (
    tester,
  ) async {
    final ada = chat('Ada', 3)..pin(0.25);
    final bea = chat('Bea', 2)..pin(0.5);
    final cy = chat('Cy', 1)..pin(0.75);
    await pumpFakeChatList(tester, client);

    await drag(tester, 'Cy', -120);
    expect(cy.calls, ['tag:m.favourite:0.375']);
    expect(ada.calls, isEmpty);
    expect(bea.calls, isEmpty);
    // The row shows the new order before the server echoes it, and the
    // hold's selection was put back when the pin lifted.
    expect(rowOrder(tester, ['Ada', 'Bea', 'Cy']), ['Ada', 'Cy', 'Bea']);
    expect(find.byType(ChatListSelectionBar), findsNothing);
    await finishFakeChatList(tester, client);
  });

  testWidgets('a mouse drags a pin without holding it first', (tester) async {
    chat('Ada', 3).pin(0.25);
    final bea = chat('Bea', 2)..pin(0.5);
    await pumpFakeChatList(tester, client);

    await drag(tester, 'Bea', -120, hold: false, kind: PointerDeviceKind.mouse);
    expect(bea.calls, ['tag:m.favourite:0.125']);
    expect(rowOrder(tester, ['Ada', 'Bea']), ['Bea', 'Ada']);
    await finishFakeChatList(tester, client);
  });

  testWidgets('a finger that moves before the hold scrolls instead', (
    tester,
  ) async {
    chat('Ada', 3).pin(0.25);
    final bea = chat('Bea', 2)..pin(0.5);
    await pumpFakeChatList(tester, client);

    await drag(tester, 'Bea', -120, hold: false);
    expect(bea.calls, isEmpty);
    expect(find.byType(ChatListSelectionBar), findsNothing);
    await finishFakeChatList(tester, client);
  });

  testWidgets('a merged contact stores the order on each pinned room', (
    tester,
  ) async {
    final imsg = chat('Harrison', 5)..pin(0.125);
    final sms = chat('Harrison SMS', 4)..pin(0.125);
    final sms2 = chat('Harrison SMS 2', 3);
    final bea = chat('Bea', 2)..pin(0.5);
    final cy = chat('Cy', 1)..pin(0.75);
    setMergedContacts(client, {
      'c_1': {
        'rooms': [imsg.id, sms.id, sms2.id],
        'send_via': imsg.id,
        'updated': 1,
      },
    });
    await pumpFakeChatList(tester, client);
    expect(rowOrder(tester, ['Harrison', 'Bea', 'Cy']), [
      'Harrison',
      'Bea',
      'Cy',
    ]);

    await drag(tester, 'Harrison', 120);
    expect(imsg.calls, ['tag:m.favourite:0.625']);
    expect(sms.calls, ['tag:m.favourite:0.625']);
    // The contact's unpinned room stays unpinned.
    expect(sms2.calls, isEmpty);
    expect(bea.calls, isEmpty);
    expect(cy.calls, isEmpty);
    expect(rowOrder(tester, ['Harrison', 'Bea', 'Cy']), [
      'Bea',
      'Harrison',
      'Cy',
    ]);
    await finishFakeChatList(tester, client);
  });

  testWidgets('a long press that does not move selects the pin', (
    tester,
  ) async {
    final ada = chat('Ada', 3)..pin(0.25);
    chat('Bea', 2).pin(0.5);
    await pumpFakeChatList(tester, client);

    await tester.longPress(find.text('Ada'));
    await tester.pumpAndSettle();
    expect(find.byType(ChatListSelectionBar), findsOneWidget);
    expect(find.byType(SelectedChatMark), findsOneWidget);
    expect(ada.calls, isEmpty);
    await finishFakeChatList(tester, client);
  });

  group('a firm press', () {
    final card = find.byKey(const ValueKey('chat-peek-card'));

    Future<TestGesture> press(WidgetTester tester, String name) async {
      final at = tester.getCenter(find.text(name));
      final gesture = await tester.startGesture(at);
      await tester.pump(const Duration(milliseconds: 100));
      await sendFirmPress(tester, at);
      // Held until 900 ms after touch-down.
      await tester.pump(const Duration(milliseconds: 810));
      await tester.pumpAndSettle();
      return gesture;
    }

    testWidgets('on a pin peeks, selecting and opening nothing', (
      tester,
    ) async {
      chat('Ada', 3)
        ..pin(0.25)
        ..setMessages(['Hi Ada']);
      chat('Bea', 2)
        ..pin(0.5)
        ..setMessages(['Hi Bea']);
      await setUpFirmPress(tester);
      await pumpFakeChatList(tester, client);

      final gesture = await press(tester, 'Ada');
      expect(card, findsOneWidget);
      await gesture.up();
      await tester.pumpAndSettle();
      expect(card, findsOneWidget);
      expect(find.byType(ChatListSelectionBar), findsNothing);
      expect(find.byType(SelectedChatMark), findsNothing);
      await finishFakeChatList(tester, client);
    });

    testWidgets('does not pick the pin up when the finger then holds and '
        'moves', (tester) async {
      chat('Ada', 3)
        ..pin(0.25)
        ..setMessages(['Hi Ada']);
      final bea = chat('Bea', 2)
        ..pin(0.5)
        ..setMessages(['Hi Bea']);
      await setUpFirmPress(tester);
      await pumpFakeChatList(tester, client);

      final gesture = await press(tester, 'Bea');
      await tester.pump(const Duration(seconds: 1));
      for (var i = 0; i < 10; i++) {
        await gesture.moveBy(const Offset(-12, 0));
        await tester.pump(const Duration(milliseconds: 16));
      }
      await gesture.up();
      await tester.pumpAndSettle();
      expect(bea.calls, isNot(contains(startsWith('tag:'))));
      expect(find.byType(ChatListSelectionBar), findsNothing);
      await finishFakeChatList(tester, client);
    });

    testWidgets('after a hold has selected the pin does nothing', (
      tester,
    ) async {
      chat('Ada', 3)
        ..pin(0.25)
        ..setMessages(['Hi Ada']);
      await setUpFirmPress(tester);
      await pumpFakeChatList(tester, client);

      final at = tester.getCenter(find.text('Ada'));
      final gesture = await tester.startGesture(at);
      await tester.pump(const Duration(milliseconds: 600));
      await sendFirmPress(tester, at);
      await gesture.up();
      await tester.pumpAndSettle();
      expect(card, findsNothing);
      expect(find.byType(SelectedChatMark), findsOneWidget);
      await finishFakeChatList(tester, client);
    });

    group('with pressure', () {
      late FakeChatListRoom bea;

      Future<PressingFinger> pumpPins(WidgetTester tester) async {
        chat('Ada', 3)
          ..pin(0.25)
          ..setMessages(['Hi Ada']);
        bea = chat('Bea', 2)
          ..pin(0.5)
          ..setMessages(['Hi Bea']);
        await setUpFirmPress(tester);
        await pumpFakeChatList(tester, client);
        return PressingFinger(tester, tester.getCenter(find.text('Bea')));
      }

      /// Exactly the peek, or exactly the hold's selection, or neither.
      void expectOnly({bool peek = false, bool select = false}) {
        expect(card, peek ? findsOneWidget : findsNothing);
        expect(
          find.byType(SelectedChatMark),
          select ? findsOneWidget : findsNothing,
        );
        expect(bea.calls, isNot(contains(startsWith('tag:'))));
      }

      Offset slotLeft(WidgetTester tester) =>
          Offset(-120 * pinSlot(tester) / 112, 0);

      Future<void> end(WidgetTester tester, PressingFinger finger) async {
        await finger.lift();
        await finishFakeChatList(tester, client);
      }

      testWidgets('the measured firm press opens at about 792 ms, and not '
          'before', (tester) async {
        final finger = await pumpPins(tester);
        await finger.play(firmCurve.sublist(0, 5));
        await finger.waitUntil(788);
        expectOnly();
        await finger.waitUntil(796);
        expectOnly(peek: true);
        await tester.pumpAndSettle();
        expectOnly(peek: true);
        await finger.lift();
        expectOnly(peek: true);
        await finishFakeChatList(tester, client);
      });

      testWidgets('held with jitter opens, and does not lift the pin after', (
        tester,
      ) async {
        final finger = await pumpPins(tester);
        // Armed at 190, then just over 160: slow, open at about 1322 ms.
        await finger.play([(0, 60), (150, 190), (400, 161), (850, 162)]);
        await finger.waitUntil(1315);
        expectOnly();
        await finger.waitUntil(1330);
        expectOnly(peek: true);
        await tester.pumpAndSettle();
        await finger.drag(const Offset(-40, 0), pressure: 210);
        expectOnly(peek: true);
        await end(tester, finger);
      });

      testWidgets('eased off at 600 ms holds once drained, then drags', (
        tester,
      ) async {
        final finger = await pumpPins(tester);
        await finger.play(easedCurve.sublist(0, 4));
        await finger.waitUntil(599);
        expectOnly();
        // 0.51 of the progress drains in about 154 ms.
        await finger.press(600, 120);
        await finger.waitUntil(745);
        expectOnly();
        await finger.waitUntil(760);
        expectOnly(select: true);
        await finger.waitUntil(1500);
        expectOnly(select: true);
        await finger.drag(slotLeft(tester));
        await finger.lift();
        expect(bea.calls, ['tag:m.favourite:0.125']);
        expect(rowOrder(tester, ['Ada', 'Bea']), ['Bea', 'Ada']);
        expect(find.byType(ChatListSelectionBar), findsNothing);
        expect(card, findsNothing);
        await finishFakeChatList(tester, client);
      });

      testWidgets('moved 36 away after the hold time drags', (tester) async {
        final finger = await pumpPins(tester);
        await finger.play(firmCurve.sublist(0, 5));
        expectOnly();
        await finger.drag(slotLeft(tester), pressure: 210);
        await finger.lift();
        expect(bea.calls, ['tag:m.favourite:0.125']);
        expect(find.byType(ChatListSelectionBar), findsNothing);
        expect(card, findsNothing);
        await finishFakeChatList(tester, client);
      });

      testWidgets('moved 36 away after arming does neither', (tester) async {
        final finger = await pumpPins(tester);
        await finger.play([(0, 60), (150, 190)]);
        await finger.drag(slotLeft(tester), pressure: 210);
        await finger.waitUntil(2000);
        expectOnly();
        await end(tester, finger);
      });

      testWidgets('lifted at 700 ms selects', (tester) async {
        final finger = await pumpPins(tester);
        await finger.play(firmCurve.sublist(0, 5));
        await finger.waitUntil(700);
        expectOnly();
        await finger.lift();
        expectOnly(select: true);
        await finishFakeChatList(tester, client);
      });

      testWidgets('lifted at 200 ms taps', (tester) async {
        final finger = await pumpPins(tester);
        await finger.play([(0, 60), (100, 190), (200, 210)]);
        await finger.lift();
        expectOnly();
        expect(find.text('Bea'), findsNothing);
        await finishFakeChatList(tester, client);
      });

      testWidgets('a normal hold selects at 500 ms', (tester) async {
        final finger = await pumpPins(tester);
        await finger.play(normalCurve.sublist(0, 3));
        await finger.waitUntil(499);
        expectOnly();
        await finger.waitUntil(500);
        expectOnly(select: true);
        await finger.play(normalCurve.sublist(3));
        await finger.waitUntil(2500);
        expectOnly(select: true);
        await end(tester, finger);
      });

      testWidgets('a second finger makes it a hold', (tester) async {
        final finger = await pumpPins(tester);
        await finger.play(firmCurve.sublist(0, 5));
        final other = await tester.startGesture(const Offset(400, 550));
        await tester.pump();
        expectOnly(select: true);
        await other.up();
        await finger.waitUntil(1500);
        expectOnly(select: true);
        await end(tester, finger);
      });

      testWidgets('a cancelled touch does nothing', (tester) async {
        final finger = await pumpPins(tester);
        await finger.play(firmCurve.sublist(0, 5));
        await finger.cancel();
        await tester.pump(const Duration(seconds: 2));
        expectOnly();
        await finishFakeChatList(tester, client);
      });

      testWidgets('a deep press arms, and easing off holds', (tester) async {
        final finger = await pumpPins(tester);
        await finger.play([(0, 60), (150, 165)]);
        await sendFirmPress(tester, finger.position);
        await finger.waitUntil(650);
        expectOnly();
        // 0.43 of the progress drains in about 129 ms.
        await finger.press(700, 150);
        expectOnly();
        await finger.waitUntil(835);
        expectOnly(select: true);
        await end(tester, finger);
      });
    });

    testWidgets('without usable pressure a deep press is held for 900 ms', (
      tester,
    ) async {
      chat('Ada', 3)
        ..pin(0.25)
        ..setMessages(['Hi Ada']);
      await setUpFirmPress(tester);
      await pumpFakeChatList(tester, client);
      final at = tester.getCenter(find.text('Ada'));
      final gesture = await tester.startGesture(at);
      await tester.pump(const Duration(milliseconds: 150));
      await sendFirmPress(tester, at);
      await tester.pump(const Duration(milliseconds: 749));
      expect(card, findsNothing);
      expect(find.byType(SelectedChatMark), findsNothing);
      await tester.pump(const Duration(milliseconds: 1));
      await tester.pumpAndSettle();
      expect(card, findsOneWidget);
      await gesture.up();
      await tester.pumpAndSettle();
      await finishFakeChatList(tester, client);
    });

    testWidgets('a hold then a drag still reorders where deep press '
        'is supported', (tester) async {
      chat('Ada', 3)
        ..pin(0.25)
        ..setMessages(['Hi Ada']);
      final bea = chat('Bea', 2)
        ..pin(0.5)
        ..setMessages(['Hi Bea']);
      await setUpFirmPress(tester);
      await pumpFakeChatList(tester, client);

      await drag(tester, 'Bea', -120);
      expect(bea.calls, ['tag:m.favourite:0.125']);
      expect(card, findsNothing);
      await finishFakeChatList(tester, client);
    });

    testWidgets('is stood in for, without deep press, by holding a long '
        'press on', (tester) async {
      chat('Ada', 3)
        ..pin(0.25)
        ..setMessages(['Hi Ada']);
      await setUpFirmPress(tester, supported: false);
      await pumpFakeChatList(tester, client);

      final gesture = await tester.startGesture(
        tester.getCenter(find.text('Ada')),
      );
      await tester.pump(const Duration(milliseconds: 600));
      expect(find.byType(SelectedChatMark), findsOneWidget);
      await tester.pump(const Duration(milliseconds: 700));
      await tester.pumpAndSettle();
      expect(card, findsOneWidget);
      // The hold's selection is put back, as when a pin lifts.
      expect(find.byType(SelectedChatMark), findsNothing);
      await gesture.up();
      await tester.pumpAndSettle();
      await finishFakeChatList(tester, client);
    });
  });

  /// The speech bubble of the unread pin whose preview is [text].
  Rect bubble(WidgetTester tester, String text) => tester.getRect(
    find
        .ancestor(
          of: find.text(text),
          matching: find.byWidgetPredicate(
            (widget) => widget is Container && widget.decoration != null,
          ),
        )
        .first,
  );

  testWidgets('pins that overflow sit 112 apart, bubbles 16 apart', (
    tester,
  ) async {
    for (var day = 30; day > 20; day--) {
      chat('Pin$day', day, unread: 1).pin();
    }
    await pumpFakeChatList(tester, client);

    expect(pinSlot(tester), 112);
    // Long previews fill each bubble to its widest.
    final first = bubble(tester, 'hello from Pin30');
    final second = bubble(tester, 'hello from Pin29');
    expect(first.width, 96);
    expect(second.left - first.right, 16);
    await finishFakeChatList(tester, client);
  });

  testWidgets('the bubble sits 19 above the avatar, a tail under it', (
    tester,
  ) async {
    chat('Ada', 3, unread: 1).pin();
    chat('Bea', 2);
    await pumpFakeChatList(tester, client);

    final avatar = tester.getRect(pinnedAvatars().first);
    final speech = bubble(tester, 'hello from Ada');
    expect(speech.top - avatar.top, -19);
    final tail = find.byWidgetPredicate(
      (widget) => widget.runtimeType.toString() == '_BubbleTail',
    );
    expect(tail, findsOneWidget);
    final tailRect = tester.getRect(tail);
    expect(tailRect.top, speech.bottom);
    expect(tailRect.center.dx, speech.center.dx);
    // The row keeps 8 above the bubbles and the 19 they stand above their
    // avatars, so its height is the same with or without bubbles.
    expect(tester.getSize(find.byType(ReorderableList)).height, 140);
    await finishFakeChatList(tester, client);
  });

  testWidgets('unread pins say so in bold and a bubble, without a dot', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    chat('Ada', 3, unread: 3).pin();
    chat('Bea', 2).pin();
    chat('Cy', 1);
    await pumpFakeChatList(tester, client);

    // No dot before the names.
    expect(
      find.descendant(
        of: find.byType(ReorderableList),
        matching: find.byWidgetPredicate(
          (widget) =>
              widget is Container &&
              widget.constraints?.maxWidth == 8 &&
              widget.constraints?.maxHeight == 8,
        ),
      ),
      findsNothing,
    );
    FontWeight? weight(String name) =>
        tester.widget<Text>(find.text(name)).style?.fontWeight;
    expect(weight('Ada'), FontWeight.w700);
    expect(weight('Bea'), isNot(FontWeight.w700));
    // Only the unread pin shows its newest message.
    expect(find.text('hello from Ada'), findsOneWidget);
    expect(find.text('hello from Bea'), findsNothing);
    // A screen reader hears what the dot showed.
    expect(find.bySemanticsLabel(RegExp(r'Unread: 3')), findsOneWidget);
    semantics.dispose();
    await finishFakeChatList(tester, client);
  });

  testWidgets('a pin name sits centred under its avatar', (tester) async {
    chat('Ada', 3, unread: 1).pin();
    chat('Bea', 2).pin();
    chat('Cy', 1);
    await pumpFakeChatList(tester, client);

    final avatars =
        pinnedAvatars()
            .evaluate()
            .map((e) => tester.getCenter(find.byWidget(e.widget)).dx)
            .toList()
          ..sort();
    expect(tester.getCenter(find.text('Ada')).dx, avatars[0]);
    expect(tester.getCenter(find.text('Bea')).dx, avatars[1]);
    await finishFakeChatList(tester, client);
  });

  testWidgets('an unread pin past the right edge shows a count there', (
    tester,
  ) async {
    // Ten pins are wider than the 800dp test screen; the unread one is
    // last.
    for (var i = 0; i < 10; i++) {
      chat('Pin$i', 20 - i, unread: i == 9 ? 1 : 0).pin((i + 1) / 11);
    }
    await pumpFakeChatList(tester, client);
    expect(find.text('1'), findsOneWidget);

    await tester.tap(find.text('1'));
    await tester.pumpAndSettle();
    expect(find.text('1'), findsNothing);
    expect(tester.getTopRight(find.text('Pin9')).dx, lessThanOrEqualTo(800));
    await finishFakeChatList(tester, client);
  });
  testWidgets('a read pin\'s name recedes, an unread one is bold', (
    tester,
  ) async {
    chat('Ana', 2).pin(1);
    chat('Bo', 1, unread: 3).pin(2);
    await pumpFakeChatList(tester, client);
    final scheme = Theme.of(tester.element(find.text('Ana'))).colorScheme;
    TextStyle style(String name) => tester
        .widgetList<RichText>(find.byType(RichText))
        .firstWhere((t) => t.text.toPlainText() == name)
        .text
        .style!;
    expect(style('Ana').color, scheme.onSurfaceVariant);
    expect(style('Bo').color, scheme.onSurface);
    expect(style('Bo').fontWeight, FontWeight.w700);
    await finishFakeChatList(tester, client);
  });
  testWidgets('a right-click on a pin opens the chat menu at the cursor', (
    tester,
  ) async {
    chat('Ana', 2).pin(1);
    chat('Bo', 1).pin(2);
    await pumpFakeChatList(tester, client);
    final pin = tester.getCenter(find.text('Ana'));
    await tester.tapAt(pin, buttons: kSecondaryButton);
    await tester.pumpAndSettle();
    expect(find.byType(ChatListSelectionBar), findsNothing);
    final unpin = find.text('Unpin');
    expect(unpin, findsOneWidget);
    // The menu opens where the cursor is.
    expect((tester.getTopLeft(unpin) - pin).distance, lessThan(80));

    await tester.tap(unpin);
    await tester.pumpAndSettle();
    expect(rooms['!ana:x']!.calls, ['favourite:false']);
    await finishFakeChatList(tester, client);
  });

  testWidgets('a right-click on a pin while selecting picks it too', (
    tester,
  ) async {
    chat('Ana', 2).pin(1);
    chat('Bo', 1).pin(2);
    await pumpFakeChatList(tester, client);
    await tester.longPress(find.text('Ana'));
    await tester.pumpAndSettle();
    expect(find.byType(ChatListSelectionBar), findsOneWidget);
    await tester.tapAt(
      tester.getCenter(find.text('Bo')),
      buttons: kSecondaryButton,
    );
    await tester.pumpAndSettle();
    expect(find.text('Unpin'), findsNothing);
    expect(find.text('2'), findsOneWidget);
    await finishFakeChatList(tester, client);
  });
}
