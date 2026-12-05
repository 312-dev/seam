// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:fluffychat/pages/chat/message_menu_layout.dart';
import 'package:flutter/painting.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  // The chat pane of a 1100 wide desktop window, beside a 360 wide chat
  // list, and the menu's reaction pill and action card.
  const pane = Rect.fromLTWH(360, 0, 740, 800);
  const pill = Size(296, 48);
  const menu = Size(220, 300);
  // What the menu may use: the pane less its 8 margin.
  const top = 8.0;
  const bottom = 800 - 8.0;

  MessageMenuLayout layOut(
    Rect bubble, {
    Rect pane = pane,
    EdgeInsets insets = EdgeInsets.zero,
    Size? pill = pill,
    Size menu = menu,
    bool alignRight = false,
  }) => MessageMenuLayout.layOut(
    bubble: bubble,
    pane: pane,
    insets: insets,
    pill: pill,
    menu: menu,
    alignRight: alignRight,
  );

  test('in the middle of the pane the bubble stays where it is, the pill 8 '
      'above it and the card 8 below it', () {
    const bubble = Rect.fromLTWH(380, 300, 200, 40);
    final layout = layOut(bubble);
    expect(layout.offset, Offset.zero);
    expect(layout.scale, 1);
    expect(layout.bubble, bubble);
    expect(layout.pill, const Rect.fromLTWH(380, 300 - 8 - 48, 296, 48));
    expect(layout.menu, const Rect.fromLTWH(380, 340 + 8, 220, 300));
  });

  test('near the bottom the bubble slides up until the card fits', () {
    const bubble = Rect.fromLTWH(380, 700, 200, 40);
    final layout = layOut(bubble);
    expect(layout.scale, 1);
    expect(layout.menu.bottom, bottom);
    expect(layout.bubble.top, bottom - 300 - 8 - 40);
    expect(layout.offset, Offset(0, layout.bubble.top - 700));
    expect(layout.pill!.bottom, layout.bubble.top - 8);
  });

  test('near the top the bubble slides down until the pill fits', () {
    const bubble = Rect.fromLTWH(380, 20, 200, 40);
    final layout = layOut(bubble);
    expect(layout.scale, 1);
    expect(layout.pill!.top, top);
    expect(layout.bubble.top, top + 48 + 8);
    expect(layout.offset, const Offset(0, top + 48 + 8 - 20));
    expect(layout.menu.top, layout.bubble.bottom + 8);
  });

  test('a bubble partly scrolled off the top comes down into the pane', () {
    const bubble = Rect.fromLTWH(380, -100, 200, 160);
    final layout = layOut(bubble);
    expect(layout.bubble.top, top + 48 + 8);
    expect(layout.bubble.size, bubble.size);
  });

  test('without a pill (no right to react) the bubble only needs room for '
      'the card', () {
    const bubble = Rect.fromLTWH(380, 4, 200, 40);
    final layout = layOut(bubble, pill: null);
    expect(layout.pill, isNull);
    expect(layout.bubble.top, top);
    expect(layout.menu.top, top + 40 + 8);
  });

  test('a bubble taller than the pane shrinks until all three fit, keeping '
      'its left edge', () {
    const bubble = Rect.fromLTWH(380, -200, 300, 1200);
    final layout = layOut(bubble);
    const room = bottom - top - (48 + 8) - (8 + 300);
    expect(layout.scale, closeTo(room / 1200, 1e-9));
    expect(layout.bubble.height, closeTo(room, 1e-9));
    expect(layout.bubble.width, closeTo(300 * room / 1200, 1e-9));
    expect(layout.bubble.left, bubble.left);
    expect(layout.pill!.top, top);
    expect(layout.menu.bottom, closeTo(bottom, 1e-9));
    expect(layout.menu.height, 300);
  });

  test('a tall outgoing bubble shrinks towards its right edge', () {
    const bubble = Rect.fromLTWH(780, 0, 300, 1200);
    final layout = layOut(bubble, alignRight: true);
    expect(layout.scale, lessThan(1));
    expect(layout.bubble.right, bubble.right);
    expect(layout.pill!.right, bubble.right);
    expect(layout.menu.right, bubble.right);
    // Scaled about its top left corner, which moves by the width it lost.
    expect(
      layout.offset.dx,
      closeTo(bubble.width * (1 - layout.scale), 1e-9),
    );
  });

  test('the shrinking stops at the floor and the card is cut short to '
      'scroll', () {
    const bubble = Rect.fromLTWH(380, 0, 300, 1200);
    const longMenu = Size(220, 900);
    final layout = layOut(bubble, menu: longMenu);
    expect(layout.bubble.height, MessageMenuLayout.minLiftedHeight);
    expect(layout.bubble.top, top + 48 + 8);
    expect(layout.menu.top, layout.bubble.bottom + 8);
    expect(layout.menu.bottom, bottom);
    expect(layout.menu.height, lessThan(longMenu.height));
    // A card laid out within the most it can have needs no cutting.
    final most = MessageMenuLayout.maxMenuHeight(
      bubbleHeight: bubble.height,
      pane: pane,
      insets: EdgeInsets.zero,
      pill: pill,
    );
    expect(most, layout.menu.height);
  });

  test('a short bubble is never scaled, even when the card is too long', () {
    const bubble = Rect.fromLTWH(380, 300, 200, 40);
    final layout = layOut(bubble, menu: const Size(220, 900));
    expect(layout.scale, 1);
    expect(layout.bubble.size, bubble.size);
  });

  test('incoming: the pill and the card line up with the bubble\'s left '
      'edge', () {
    const bubble = Rect.fromLTWH(420, 300, 150, 40);
    final layout = layOut(bubble);
    expect(layout.pill!.left, bubble.left);
    expect(layout.menu.left, bubble.left);
  });

  test('outgoing: the pill and the card line up with the bubble\'s right '
      'edge', () {
    const bubble = Rect.fromLTWH(930, 300, 150, 40);
    final layout = layOut(bubble, alignRight: true);
    expect(layout.bubble, bubble);
    expect(layout.pill!.right, bubble.right);
    expect(layout.menu.right, bubble.right);
  });

  test('in the two-pane layout nothing crosses into the chat list', () {
    // An outgoing bubble in a narrow pane, its pill wider than the room
    // left of the bubble's right edge.
    const narrow = Rect.fromLTWH(360, 0, 300, 800);
    const bubble = Rect.fromLTWH(560, 300, 92, 40);
    final layout = layOut(bubble, pane: narrow, alignRight: true);
    expect(layout.pill!.left, 360 + 8);
    expect(layout.menu.left, greaterThanOrEqualTo(360 + 8));
  });

  group('a 412 wide phone', () {
    const phone = Rect.fromLTWH(0, 0, 412, 900);
    // The status bar and the gesture bar.
    const insets = EdgeInsets.only(top: 24, bottom: 48);

    test('an outgoing bubble keeps its right edge, the pill and the card '
        'under it', () {
      const bubble = Rect.fromLTWH(154, 400, 250, 40);
      final layout = layOut(
        bubble,
        pane: phone,
        insets: insets,
        alignRight: true,
      );
      expect(layout.bubble, bubble);
      expect(layout.pill!.right, 404);
      expect(layout.menu.right, 404);
    });

    test('an incoming bubble far to the right moves its card in from the '
        'edge', () {
      const bubble = Rect.fromLTWH(200, 400, 120, 40);
      final layout = layOut(
        bubble,
        pane: phone,
        insets: insets,
        menu: const Size(280, 300),
      );
      expect(layout.menu.right, 412 - 8);
      expect(layout.menu.left, 412 - 8 - 280);
      expect(layout.pill!.right, lessThanOrEqualTo(412 - 8));
    });

    test('the status bar and the gesture bar stay clear', () {
      final high = layOut(
        const Rect.fromLTWH(56, 30, 200, 40),
        pane: phone,
        insets: insets,
      );
      expect(high.pill!.top, 24 + 8);
      final low = layOut(
        const Rect.fromLTWH(56, 860, 200, 40),
        pane: phone,
        insets: insets,
      );
      expect(low.menu.bottom, 900 - 48 - 8);
    });

    test('a pill wider than the window is narrowed to it', () {
      final layout = layOut(
        const Rect.fromLTWH(56, 400, 200, 40),
        pane: phone,
        insets: insets,
        pill: const Size(420, 48),
      );
      expect(layout.pill!.left, 8);
      expect(layout.pill!.width, 412 - 16);
    });
  });

  test('a window\'s insets count only where they reach into the pane', () {
    const window = Size(1100, 800);
    const windowInsets = EdgeInsets.only(top: 30, bottom: 300);
    expect(
      MessageMenuLayout.insetsOf(pane, window, windowInsets),
      const EdgeInsets.only(top: 30, bottom: 300),
    );
    // A pane that starts below the top inset is not covered by it.
    expect(
      MessageMenuLayout.insetsOf(
        const Rect.fromLTWH(360, 40, 740, 760),
        window,
        windowInsets,
      ),
      const EdgeInsets.only(bottom: 300),
    );
  });

  test('a window too small for anything still lays out without throwing', () {
    final layout = layOut(
      const Rect.fromLTWH(10, 10, 200, 400),
      pane: const Rect.fromLTWH(0, 0, 100, 60),
    );
    expect(layout.bubble.height, MessageMenuLayout.minLiftedHeight);
    expect(layout.menu.height, 0);
  });
}
