// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:fluffychat/utils/handoff_page.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  test('a handoff is taken once, and a cancelled one not at all', () {
    expect(PageHandoff.take(), isFalse);
    PageHandoff.expect();
    expect(PageHandoff.take(), isTrue);
    expect(PageHandoff.take(), isFalse);
    PageHandoff.expect();
    PageHandoff.cancel();
    expect(PageHandoff.take(), isFalse);
  });

  testWidgets('a handoff page enters at once and leaves as a page does', (
    tester,
  ) async {
    late BuildContext context;
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (c) {
            context = c;
            return const SizedBox();
          },
        ),
      ),
    );
    // A route reads its transition from the theme once it is on a
    // navigator.
    Future<TransitionRoute> pushed(Page page) async {
      final route = page.createRoute(context) as TransitionRoute;
      Navigator.of(context).push(route);
      await tester.pumpAndSettle();
      return route;
    }

    final usual = await pushed(const MaterialPage(child: SizedBox()));
    final instant = await pushed(
      const HandoffPage(enterInstantly: true, child: SizedBox()),
    );
    final plain = await pushed(const HandoffPage(child: SizedBox()));
    expect(instant.transitionDuration, Duration.zero);
    expect(instant.reverseTransitionDuration, usual.reverseTransitionDuration);
    expect(plain.transitionDuration, usual.transitionDuration);
    expect(plain.reverseTransitionDuration, usual.reverseTransitionDuration);
  });

  // A window that crosses the two-column width moves a page beside the
  // chat list or away from it. The page keeps its route, and its transition
  // (the iOS one here, which a back swipe also drives) follows the layout
  // it is in by then.
  for (final createdBeside in [true, false]) {
    testWidgets('a page made ${createdBeside ? 'beside the list' : 'alone'} '
        'keeps its route and leaves as its new layout does', (tester) async {
      var beside = createdBeside;
      var second = true;
      late StateSetter rebuild;
      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData(platform: TargetPlatform.iOS),
          // The only navigator, so the only page transitions are its pages'.
          builder: (context, _) => StatefulBuilder(
            builder: (context, setState) {
              rebuild = setState;
              return Navigator(
                pages: [
                  HandoffPage(
                    key: const ValueKey('first'),
                    beside: beside,
                    child: const Text('first'),
                  ),
                  if (second)
                    HandoffPage(
                      key: const ValueKey('second'),
                      beside: beside,
                      child: const Text('second'),
                    ),
                ],
                onDidRemovePage: (_) {},
              );
            },
          ),
        ),
      );
      await tester.pumpAndSettle();
      final route = ModalRoute.of(tester.element(find.text('second')));
      Finder transition() => find.ancestor(
        of: find.text('second'),
        matching: find.byType(CupertinoPageTransition),
      );
      expect(transition(), beside ? findsNothing : findsOneWidget);

      rebuild(() => beside = !beside);
      await tester.pump();
      expect(ModalRoute.of(tester.element(find.text('second'))), same(route));
      expect(transition(), beside ? findsNothing : findsOneWidget);

      rebuild(() => second = false);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      // Beside the list it goes at once; alone it slides away first.
      expect(find.text('second'), beside ? findsNothing : findsOneWidget);
      await tester.pumpAndSettle();
      expect(find.text('second'), findsNothing);
    });
  }
}
