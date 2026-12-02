// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:fluffychat/pages/chat/emoji_popover.dart';
import 'package:flutter/painting.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  // The emoji button's 48 target, 24 glyph centred in it, at the right of
  // a composer pill whose top is at 700.
  const button = Rect.fromLTWH(1180, 712, 48, 48);
  const glyphRight = 1180 + 24 + 12.0;
  const pill = Rect.fromLTWH(560, 700, 720, 72);

  test('the popover hangs from the glyph\'s right edge, 8 above the pill', () {
    final rect = EmojiPopoverGeometry.rectFor(
      button: button,
      pill: pill,
      window: const Size(1300, 820),
    );
    expect(rect.right, glyphRight);
    expect(rect.bottom, pill.top - 8);
    expect(rect.size, const Size(360, 420));
  });

  test('a window too narrow keeps it 12 from both edges', () {
    final rect = EmojiPopoverGeometry.rectFor(
      button: const Rect.fromLTWH(220, 612, 48, 48),
      pill: const Rect.fromLTWH(8, 600, 304, 72),
      window: const Size(320, 720),
    );
    expect(rect.left, 12);
    expect(rect.right, 320 - 12);
  });

  test('a glyph near the left edge pushes it right, not out of the window', () {
    final rect = EmojiPopoverGeometry.rectFor(
      button: const Rect.fromLTWH(100, 612, 48, 48),
      pill: const Rect.fromLTWH(8, 600, 600, 72),
      window: const Size(800, 720),
    );
    expect(rect.left, 12);
    expect(rect.width, 360);
  });

  test('a short window keeps it 12 below the top', () {
    final rect = EmojiPopoverGeometry.rectFor(
      button: button,
      pill: const Rect.fromLTWH(560, 300, 720, 72),
      window: const Size(1300, 400),
    );
    expect(rect.top, 12);
    expect(rect.bottom, 300 - 8);
  });
}
