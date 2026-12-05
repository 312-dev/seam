// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

// ignore_for_file: depend_on_referenced_packages

import 'package:fluffychat/config/setting_keys.dart';
import 'package:fluffychat/config/themes.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pages/bootstrap/view_model/bootstrap_view_model.dart';
import 'package:fluffychat/pages/bootstrap/widgets/bootstrap_steps.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:matrix/matrix.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../utils/message_search/search_test_client.dart';

/// An account whose crypto identity is on [count] other devices, none of
/// them this one.
class _OtherDevices extends BootstrapCrypto {
  final int count;
  _OtherDevices(super.client, this.count);

  @override
  Future<CryptoIdentityState> state() async => (
    connected: false,
    crossSigningEnabled: true,
    initialized: true,
    keyBackupEnabled: true,
  );

  @override
  Future<List<DeviceKeys>> confirmedDevices() async => [
    for (var i = 0; i < count; i++)
      DeviceKeys.fromJson({
        'user_id': client.userID,
        'device_id': 'DEVICE$i',
        'algorithms': ['m.megolm.v1.aes-sha2'],
        'keys': <String, Object?>{},
        'signatures': <String, Object?>{},
        'unsigned': {'device_display_name': 'Seam on Windows laptop $i'},
      }, client),
  ];
}

/// "Confirm it's you" after sign-in: in a wide window the step is a card
/// floating on the brand background, below the window's top inset (the
/// Windows title bar), so the card itself starts with its own toolbar and
/// no inset; in a narrow window or on a phone the step fills the window and
/// keeps clear of the inset. Content taller than the card scrolls, with the
/// scroll bar showing.
void main() {
  late Client client;

  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    await AppSettings.init(loadWebConfigFile: false);
  });
  setUp(() async => client = await createSearchTestClient());
  tearDown(() => client.dispose(closeDatabase: true));

  Future<BootstrapViewModel> pumpConfirm(
    WidgetTester tester, {
    required Size size,
    required double topInset,
    int devices = 1,
  }) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = size;
    addTearDown(tester.view.reset);
    final viewModel = await tester.runAsync(() async {
      final viewModel = BootstrapViewModel(
        client: client,
        reset: false,
        crypto: _OtherDevices(client, devices),
      );
      while (viewModel.step == BootstrapStep.loading ||
          viewModel.value.connectedDevices == null) {
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
      // The rest of its start, which ends after the devices are known.
      await Future<void>.delayed(const Duration(milliseconds: 50));
      return viewModel;
    });
    addTearDown(viewModel!.dispose);
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: L10n.localizationsDelegates,
        supportedLocales: L10n.supportedLocales,
        // As the Windows title bar (or a phone's status bar) pads the app.
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(
            padding: EdgeInsets.only(top: topInset),
            viewPadding: EdgeInsets.only(top: topInset),
          ),
          child: Theme(
            data: FluffyThemes.buildTheme(context, Brightness.dark),
            child: child!,
          ),
        ),
        home: ConfirmIdentityStep(viewModel),
      ),
    );
    await tester.pumpAndSettle();
    return viewModel;
  }

  Rect card(WidgetTester tester) =>
      tester.getRect(find.byKey(const Key('LoginScaffold')));

  Finder notNow() => find.widgetWithText(TextButton, 'Not now');

  double toolbar(WidgetTester tester) =>
      Theme.of(tester.element(notNow())).appBarTheme.toolbarHeight!;

  testWidgets('wide: the card starts with its toolbar, not the window inset', (
    tester,
  ) async {
    await pumpConfirm(tester, size: const Size(1440, 810), topInset: 48);
    final top = card(tester).top;
    // Below the title bar, not under it.
    expect(top, greaterThanOrEqualTo(48));
    // Not now sits in the middle of the card's toolbar.
    expect(
      tester.getCenter(notNow()).dy - top,
      toolbar(tester) / 2,
      reason: 'from the card top to the middle of Not now',
    );
  });

  for (final (name, size, inset) in [
    ('a narrow window', const Size(700, 810), 48.0),
    ('a phone', const Size(400, 860), 24.0),
  ]) {
    testWidgets('$name: the step fills it and keeps clear of the inset', (
      tester,
    ) async {
      await pumpConfirm(tester, size: size, topInset: inset);
      expect(card(tester).top, 0);
      expect(tester.getCenter(notNow()).dy, inset + toolbar(tester) / 2);
    });
  }

  testWidgets('wide, with many devices: the content scrolls under a scroll '
      'bar that shows, and the recovery key option scrolls into view', (
    tester,
  ) async {
    await pumpConfirm(
      tester,
      size: const Size(1440, 810),
      topInset: 48,
      devices: 9,
    );
    final content = find.descendant(
      of: find.byKey(const Key('LoginScaffold')),
      matching: find.byType(SingleChildScrollView),
    );
    final scrollable = tester.state<ScrollableState>(
      find.descendant(of: content, matching: find.byType(Scrollable)),
    );
    expect(
      scrollable.position.maxScrollExtent,
      greaterThan(0),
      reason: 'taller than the card',
    );
    final scrollbars = tester
        .widgetList<RawScrollbar>(
          find.ancestor(
            of: content,
            matching: find.byWidgetPredicate(
              (widget) => widget is RawScrollbar,
            ),
          ),
        )
        .where((scrollbar) => scrollbar.thumbVisibility ?? false);
    expect(scrollbars, isNotEmpty, reason: 'a scroll bar that shows');

    final recoveryKey = find.text('Use recovery key');
    await tester.ensureVisible(recoveryKey);
    await tester.pumpAndSettle();
    final viewport = tester.getRect(content);
    final option = tester.getRect(recoveryKey);
    expect(option.top, greaterThanOrEqualTo(viewport.top));
    expect(option.bottom, lessThanOrEqualTo(viewport.bottom));
  });
}
