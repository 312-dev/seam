// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

// ignore_for_file: invalid_use_of_visible_for_testing_member

import 'dart:io';

import 'package:fluffychat/config/setting_keys.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/utils/show_update_snackbar.dart';
import 'package:fluffychat/utils/windows_package.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    await AppSettings.init(loadWebConfigFile: false);
    await AppSettings.checkForUpdates.setItem(true);
    // AppSettings keeps its store across tests.
    await AppSettings.lastUpdateCheckDate.setItem('');
  });

  tearDown(() => WindowsPackage.debugPackaged = null);

  /// Shows a page and asks it for the update banner.
  Future<void> askForBanner(WidgetTester tester) async {
    late BuildContext context;
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: L10n.localizationsDelegates,
        supportedLocales: L10n.supportedLocales,
        home: Scaffold(
          body: Builder(
            builder: (c) {
              context = c;
              return const SizedBox();
            },
          ),
        ),
      ),
    );
    // The localizations load before the page is built.
    await tester.pumpAndSettle();
    // The test binding answers every HTTP request with 400, so a check
    // that is made finds nothing to offer.
    await tester.runAsync(
      () => UpdateNotifier.showUpdateAvailableBanner(context),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('the direct download build looks for a newer installer', (
    tester,
  ) async {
    WindowsPackage.debugPackaged = false;
    await askForBanner(tester);
    expect(AppSettings.lastUpdateCheckDate.value, isNotEmpty);
  }, skip: !Platform.isWindows);

  testWidgets('the Store build is updated by the Store alone', (tester) async {
    WindowsPackage.debugPackaged = true;
    await askForBanner(tester);
    expect(AppSettings.lastUpdateCheckDate.value, isEmpty);
    expect(find.byType(MaterialBanner), findsNothing);
  }, skip: !Platform.isWindows);
}
