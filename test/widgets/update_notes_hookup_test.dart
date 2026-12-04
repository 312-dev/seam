// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

// ignore_for_file: invalid_use_of_visible_for_testing_member

import 'dart:convert';

import 'package:fluffychat/config/setting_keys.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pages/settings/self_update_settings.dart';
import 'package:fluffychat/utils/self_update/self_updater.dart';
import 'package:fluffychat/utils/self_update/update_prompt.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// CHANGELOG.md at the tag v2.13.0, as the update prompt fetches it.
const _changelog = '''
## [2.13.0] - 2026-12-18

Reply from a notification, and choose which sounds Seam plays.

### Added

- **Reply from notifications.** Reply without opening Seam.

## [2.12.0] - 2026-12-04

Voice messages you can read.
''';

/// A direct download's updater (the Windows installer, the AppImage, the
/// tarball) that finds 2.13.0 and records what it was asked to install.
class _Updater extends UnavailableUpdater {
  final installed = <String>[];

  @override
  bool get isAvailable => true;

  @override
  bool get installsInPlace => true;

  @override
  Future<bool> getAutomaticChecks() async => true;

  @override
  Future<UpdateCheckResult> checkNow() async => UpdateAvailable(
    version: '2.13.0',
    releasePage: Uri.parse('https://github.com/312-dev/seam/releases'),
  );

  @override
  Future<UpdateInstallResult> install(UpdateAvailable update) async {
    installed.add(update.version);
    return const UpdateDownloadOpened();
  }
}

/// Every update a direct download takes, from the banner at start or from
/// Settings > Updates, first shows the notes of the versions it brings.
void main() {
  late _Updater updater;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    await AppSettings.init(loadWebConfigFile: false);
    await AppSettings.checkForUpdates.setItem(true);
    await AppSettings.lastUpdateCheckDate.setItem('');
    PackageInfo.setMockInitialValues(
      appName: 'Seam',
      packageName: 'dev.threeonetwo.seam',
      version: '2.12.0',
      buildNumber: '1',
      buildSignature: '',
    );
    updater = _Updater();
    SelfUpdater.debugInstance = updater;
  });

  tearDown(SelfUpdater.debugReset);

  Future<BuildContext> showPage(WidgetTester tester, [Widget? child]) async {
    late BuildContext context;
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: L10n.localizationsDelegates,
        supportedLocales: L10n.supportedLocales,
        home: Scaffold(
          body: Builder(
            builder: (c) {
              context = c;
              return child ?? const SizedBox();
            },
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    return context;
  }

  /// Taps [finder], lets the notes' fetch finish, and settles.
  Future<void> tapAndFetch(WidgetTester tester, Finder finder) async {
    await tester.tap(finder);
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 50)),
    );
    await tester.pumpAndSettle();
  }

  MockClient changelogAtTag() => MockClient(
    (_) async => http.Response.bytes(utf8.encode(_changelog), 200),
  );

  void expectNotesPrompt() {
    expect(find.text('Seam 2.13.0 is available'), findsOneWidget);
    expect(find.text('Version 2.13.0'), findsOneWidget);
    expect(find.text('Version 2.12.0'), findsNothing);
  }

  testWidgets("the banner's install button shows the notes first", (
    tester,
  ) async {
    await http.runWithClient(() async {
      final context = await showPage(tester);
      await tester.runAsync(() => UpdatePrompt.checkAtStart(context));
      await tester.pumpAndSettle();
      expect(find.byType(MaterialBanner), findsOneWidget);

      await tapAndFetch(tester, find.text('Update'));
      expectNotesPrompt();
      expect(updater.installed, isEmpty);

      await tester.tap(find.byKey(const ValueKey('update-now')));
      await tester.pumpAndSettle();
      expect(updater.installed, ['2.13.0']);
    }, changelogAtTag);
  });

  testWidgets('Settings installs only after the notes, and not on Later', (
    tester,
  ) async {
    await http.runWithClient(() async {
      await showPage(tester, const SelfUpdateSettings());
      await tester.runAsync(() => SelfUpdater.instance);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Check now'));
      await tester.pumpAndSettle();

      await tapAndFetch(tester, find.text('Update'));
      expectNotesPrompt();
      await tester.tap(find.byKey(const ValueKey('update-later')));
      await tester.pumpAndSettle();
      expect(updater.installed, isEmpty);

      await tapAndFetch(tester, find.text('Update'));
      await tester.tap(find.byKey(const ValueKey('update-now')));
      await tester.pumpAndSettle();
      expect(updater.installed, ['2.13.0']);
    }, changelogAtTag);
  });
}
