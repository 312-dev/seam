// SPDX-FileCopyrightText: 2019-Present Christian Kußowski
// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:fluffychat/pages/chat/events/swipe_to_reply.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  Future<int> swipe(
    WidgetTester tester,
    double dx, {
    bool rightToLeft = false,
  }) async {
    var replies = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SwipeToReply(
            rightToLeft: rightToLeft,
            onReply: () => replies++,
            child: const SizedBox(width: 200, height: 50, child: Text('msg')),
          ),
        ),
      ),
    );
    await tester.drag(find.text('msg'), Offset(dx, 0));
    await tester.pumpAndSettle();
    return replies;
  }

  testWidgets('Swiping past the threshold replies', (tester) async {
    expect(await swipe(tester, 100), 1);
    expect(await swipe(tester, -100, rightToLeft: true), 1);
  });

  testWidgets('Short or wrong direction swipes do not reply', (tester) async {
    expect(await swipe(tester, 30), 0);
    expect(await swipe(tester, -100), 0);
    expect(await swipe(tester, 100, rightToLeft: true), 0);
  });

  /// The colours of the reply mark while a swipe is held past the threshold.
  Future<(Color?, Color?)> heldMark(WidgetTester tester, Color? color) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData(colorScheme: const ColorScheme.dark()),
        home: Scaffold(
          body: SwipeToReply(
            color: color,
            onReply: () {},
            child: const SizedBox(width: 200, height: 50, child: Text('msg')),
          ),
        ),
      ),
    );
    final gesture = await tester.startGesture(tester.getCenter(find.text('msg')));
    await gesture.moveBy(const Offset(100, 0));
    await tester.pump();
    final disc = tester.widget<Material>(
      find.ancestor(
        of: find.byIcon(Icons.reply_outlined),
        matching: find.byType(Material),
      ).first,
    );
    final icon = tester.widget<Icon>(find.byIcon(Icons.reply_outlined));
    await gesture.up();
    await tester.pumpAndSettle();
    return (disc.color, icon.color);
  }

  testWidgets('the reply mark takes the colour of the network it goes out on', (
    tester,
  ) async {
    const imessageBlue = Color(0xFF0A84FF);
    final (disc, icon) = await heldMark(tester, imessageBlue);
    expect(disc, imessageBlue);
    expect(icon, const Color(0xFFFFFFFF));
  });

  testWidgets('without a network the reply mark keeps the theme colour', (
    tester,
  ) async {
    const scheme = ColorScheme.dark();
    final (disc, icon) = await heldMark(tester, null);
    expect(disc, scheme.primaryContainer);
    expect(icon, scheme.onPrimaryContainer);
  });
}
