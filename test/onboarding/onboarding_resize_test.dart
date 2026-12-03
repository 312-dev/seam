// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

// ignore_for_file: depend_on_referenced_packages

import 'package:fluffychat/config/routes.dart';
import 'package:fluffychat/config/themes.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pages/intro/intro_page.dart';
import 'package:fluffychat/pages/intro/intro_page_presenter.dart';
import 'package:fluffychat/pages/sign_in/sign_in_page.dart';
import 'package:fluffychat/widgets/matrix.dart';
import 'package:fluffychat/widgets/terms_acceptance_views.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../pages/chat_list/chat_list_fakes.dart';

class _Matrix extends FakeMatrix {
  _Matrix(super.fakeClient, super.prefs);

  @override
  bool get isMultiAccount => false;

  @override
  Matrix get widget => Matrix(clients: [fakeClient], store: prefs);
}

/// A window resized across the two-column width during sign-in keeps the
/// step it shows and what was entered on the way there.
void main() {
  late FakeChatListClient client;
  late L10n l10n;

  setUp(() async {
    client = await setUpFakeChatList('onboarding resize');
    l10n = await L10n.delegate.load(const Locale('en'));
    IntroPage.morphed = true;
  });

  tearDown(() => tearDownFakeChatList(client));

  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 10; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  Finder agreed() => find.descendant(
    of: find.byType(SignInTermsGate),
    matching: find.byType(Checkbox),
  );

  for (final (from, to) in [
    (const Size(700, 900), const Size(1200, 900)),
    (const Size(1200, 900), const Size(700, 900)),
  ]) {
    testWidgets('from ${from.width} to ${to.width} wide on the server step', (
      tester,
    ) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = from;
      addTearDown(tester.view.reset);
      final prefs = await SharedPreferences.getInstance();
      final router = GoRouter(
        initialLocation: '/home',
        routes: AppRoutes.routes,
      );
      await tester.pumpWidget(
        Provider<MatrixState>.value(
          value: _Matrix(client, prefs),
          child: MaterialApp.router(
            localizationsDelegates: L10n.localizationsDelegates,
            supportedLocales: L10n.supportedLocales,
            builder: (context, child) => Theme(
              data: FluffyThemes.buildTheme(context, Brightness.dark),
              child: child!,
            ),
            routerConfig: router,
          ),
        ),
      );
      await settle(tester);

      // Agreed to the terms, then on to "Where is your account?".
      await tester.tap(agreed());
      await tester.pump();
      expect(tester.widget<Checkbox>(agreed()).value, isTrue);
      await tester.tap(find.widgetWithText(FilledButton, l10n.signIn));
      await settle(tester);
      expect(find.text(l10n.serverStepTitle), findsOneWidget);
      Route<dynamic>? route(Type page) =>
          ModalRoute.of(tester.element(find.byType(page, skipOffstage: false)));
      final welcome = route(IntroPagePresenter);
      final server = route(ServerStepView);

      tester.view.physicalSize = to;
      await settle(tester);
      // The same routes, not new ones.
      expect(route(IntroPagePresenter), same(welcome));
      expect(route(ServerStepView), same(server));
      expect(
        router.routerDelegate.currentConfiguration.uri.toString(),
        '/home/sign_in',
      );
      expect(find.text(l10n.serverStepTitle), findsOneWidget);
      expect(find.byType(IntroPage), findsNothing, reason: 'not back');

      // Back on the welcome page, the box is still ticked.
      router.pop();
      await settle(tester);
      expect(tester.widget<Checkbox>(agreed()).value, isTrue);

      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 2));
    });
  }
}
