// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/painting.dart';

/// Where a message's menu puts its three parts, as iMessage lays out its
/// tapback menu: the message's bubble lifted over the dimmed chat, the
/// reaction pill above it and the action card below it, both lined up with
/// the bubble's own side.
///
/// All rects are in one coordinate space, the one [layOut] was given.
@immutable
class MessageMenuLayout {
  /// How far the lifted bubble's top left corner moves from the bubble's.
  final Offset offset;

  /// How much the lifted bubble is scaled about its top left corner, 1 when
  /// it fits as it is.
  final double scale;

  /// Where the lifted bubble stands, at its scaled size.
  final Rect bubble;

  /// Where the reaction pill stands, or null for a menu without one.
  final Rect? pill;

  /// Where the action card stands. It is shorter than the card asked for
  /// only when the pane has no room for all of it, and then scrolls.
  final Rect menu;

  const MessageMenuLayout({
    required this.offset,
    required this.scale,
    required this.bubble,
    required this.pill,
    required this.menu,
  });

  /// Between the pill and the bubble, and between the bubble and the card.
  static const double gap = 8;

  /// Kept clear between the menu and the edges of the pane.
  static const double margin = 8;

  /// The height a lifted bubble is not scaled below, so that a tall photo
  /// stays recognisable over a long menu in a short window. A bubble lower
  /// than this is never scaled.
  static const double minLiftedHeight = 64;

  /// The part of [pane] the menu may use: inside [insets], the parts of the
  /// pane that system bars, a notch or the keyboard cover, and [margin].
  static Rect area(Rect pane, EdgeInsets insets) {
    final left = pane.left + insets.left + margin;
    final top = pane.top + insets.top + margin;
    return Rect.fromLTRB(
      left,
      top,
      math.max(left, pane.right - insets.right - margin),
      math.max(top, pane.bottom - insets.bottom - margin),
    );
  }

  /// How much of a window's [windowInsets] (from MediaQuery's padding and
  /// view insets) reaches into [pane], a part of a window of [window] size
  /// in the window's coordinates.
  static EdgeInsets insetsOf(Rect pane, Size window, EdgeInsets windowInsets) =>
      EdgeInsets.fromLTRB(
        math.max(0, windowInsets.left - pane.left),
        math.max(0, windowInsets.top - pane.top),
        math.max(0, pane.right - (window.width - windowInsets.right)),
        math.max(0, pane.bottom - (window.height - windowInsets.bottom)),
      );

  /// The tallest the action card can be for a bubble of [bubbleHeight]:
  /// what [area] leaves under the pill and a bubble scaled down to
  /// [minLiftedHeight]. A card laid out within this always fits.
  static double maxMenuHeight({
    required double bubbleHeight,
    required Rect pane,
    required EdgeInsets insets,
    Size? pill,
  }) {
    final room = area(pane, insets).height;
    final pillSpace = pill == null ? 0.0 : pill.height + gap;
    return math.max(
      0,
      room - pillSpace - gap - math.min(bubbleHeight, minLiftedHeight),
    );
  }

  /// Lays out the menu for the bubble at [bubble] in a chat pane at [pane],
  /// with a reaction pill of [pill] size (or none) and an action card of
  /// [menu] size.
  ///
  /// The bubble stays where it is when the pill above it and the card below
  /// it fit in [area]. Otherwise it slides up or down just far enough for
  /// them to, and when even that leaves too little room, it is scaled down
  /// until all three fit, no lower than [minLiftedHeight]. Below that the
  /// card is cut short to the room left, to scroll.
  ///
  /// The pill and the card line up with the bubble's left edge, or with its
  /// right edge when [alignRight] (the user's own messages), and its scaled
  /// copy keeps that edge where it was; each is moved in from an edge of
  /// [area] it would cross.
  static MessageMenuLayout layOut({
    required Rect bubble,
    required Rect pane,
    required EdgeInsets insets,
    required Size? pill,
    required Size menu,
    required bool alignRight,
  }) {
    final room = area(pane, insets);
    final pillSpace = pill == null ? 0.0 : pill.height + gap;
    final menuSpace = gap + menu.height;
    final bubbleRoom = room.height - pillSpace - menuSpace;

    var scale = 1.0;
    if (bubble.height > bubbleRoom && bubble.height > 0) {
      final floor = math.min(bubble.height, minLiftedHeight);
      scale = math.max(bubbleRoom, floor) / bubble.height;
    }
    final width = bubble.width * scale;
    final height = bubble.height * scale;

    final top = _clamp(
      bubble.top,
      room.top + pillSpace,
      room.bottom - menuSpace - height,
    );
    final left = _clamp(
      alignRight ? bubble.right - width : bubble.left,
      room.left,
      room.right - width,
    );
    final lifted = Rect.fromLTWH(left, top, width, height);

    /// A rect of [size] lined up with the lifted bubble's side, at [y].
    Rect besideBubble(Size size, double y, {double? maxHeight}) {
      final w = math.min(size.width, room.width);
      final x = _clamp(
        alignRight ? lifted.right - w : lifted.left,
        room.left,
        room.right - w,
      );
      return Rect.fromLTWH(
        x,
        y,
        w,
        math.min(size.height, maxHeight ?? size.height),
      );
    }

    final menuTop = lifted.bottom + gap;
    return MessageMenuLayout(
      offset: lifted.topLeft - bubble.topLeft,
      scale: scale,
      bubble: lifted,
      pill: pill == null
          ? null
          : besideBubble(pill, lifted.top - gap - pill.height),
      menu: besideBubble(
        menu,
        menuTop,
        maxHeight: math.max(0, room.bottom - menuTop),
      ),
    );
  }

  /// [value] within [lower] and [upper], or [lower] where the two cross.
  static double _clamp(double value, double lower, double upper) =>
      math.max(lower, math.min(value, upper));

  @override
  String toString() =>
      'MessageMenuLayout(offset: $offset, scale: $scale, bubble: $bubble, '
      'pill: $pill, menu: $menu)';
}
