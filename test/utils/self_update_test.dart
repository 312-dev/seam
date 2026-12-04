// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

// ignore_for_file: invalid_use_of_visible_for_testing_member

import 'dart:convert';
import 'dart:io';

import 'package:fluffychat/config/setting_keys.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pages/settings/self_update_settings.dart';
import 'package:fluffychat/utils/platform_infos.dart';
import 'package:fluffychat/utils/self_update/github_release_updater.dart';
import 'package:fluffychat/utils/self_update/linux_updater.dart';
import 'package:fluffychat/utils/self_update/self_updater.dart';
import 'package:fluffychat/utils/self_update/update_prompt.dart';
import 'package:fluffychat/utils/windows_package.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    await AppSettings.init(loadWebConfigFile: false);
    await AppSettings.checkForUpdates.setItem(true);
    // AppSettings keeps its store across tests.
    await AppSettings.lastUpdateCheckDate.setItem('');
    SelfUpdater.debugReset();
  });

  tearDown(() {
    WindowsPackage.debugPackaged = null;
    PlatformInfos.debugOperatingSystem = null;
    SelfUpdater.debugReset();
  });

  /// Shows [child] in a localized page, and gives back a context inside it.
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
    // The localizations load before the page is built.
    await tester.pumpAndSettle();
    return context;
  }

  /// Runs the check at start. The test binding answers every HTTP request
  /// with 400, so a check that is made finds nothing to offer.
  Future<void> checkAtStart(WidgetTester tester) async {
    final context = await showPage(tester);
    await tester.runAsync(() => UpdatePrompt.checkAtStart(context));
    await tester.pumpAndSettle();
  }

  group('Windows', () {
    setUp(() => PlatformInfos.debugOperatingSystem = 'windows');

    testWidgets('the direct download build looks for a newer installer', (
      tester,
    ) async {
      WindowsPackage.debugPackaged = false;
      await checkAtStart(tester);
      expect(AppSettings.lastUpdateCheckDate.value, isNotEmpty);
    });

    testWidgets('the Store build is updated by the Store alone', (
      tester,
    ) async {
      WindowsPackage.debugPackaged = true;
      await checkAtStart(tester);
      expect(AppSettings.lastUpdateCheckDate.value, isEmpty);
      expect(find.byType(MaterialBanner), findsNothing);
    });

    testWidgets('turning automatic checks off stops the check at start', (
      tester,
    ) async {
      WindowsPackage.debugPackaged = false;
      await AppSettings.checkForUpdates.setItem(false);
      await checkAtStart(tester);
      expect(AppSettings.lastUpdateCheckDate.value, isEmpty);
    });

    testWidgets('Settings shows Updates in the direct download build', (
      tester,
    ) async {
      WindowsPackage.debugPackaged = false;
      await showPage(tester, const SelfUpdateSettings());
      await tester.runAsync(() => SelfUpdater.instance);
      await tester.pumpAndSettle();
      expect(find.text('Updates'), findsOneWidget);
      expect(find.text('Check for updates automatically'), findsOneWidget);
      expect(find.text('Check now'), findsOneWidget);
    });

    testWidgets('Settings shows no Updates in the Store build', (tester) async {
      WindowsPackage.debugPackaged = true;
      await showPage(tester, const SelfUpdateSettings());
      await tester.runAsync(() => SelfUpdater.instance);
      await tester.pumpAndSettle();
      expect(find.text('Updates'), findsNothing);
    });
  });

  test(
    'a Linux build without SEAM_DISTRIBUTION does not update itself',
    () async {
      PlatformInfos.debugOperatingSystem = 'linux';
      expect((await SelfUpdater.instance).isAvailable, isFalse);
    },
  );

  group('GitHub release check', () {
    setUp(
      () => PackageInfo.setMockInitialValues(
        appName: 'Seam',
        packageName: 'seam',
        version: '2.11.6',
        buildNumber: '1',
        buildSignature: '',
      ),
    );

    /// A latest release tagged [tag] with files named [assets].
    MockClient feed(String tag, List<String> assets) => MockClient(
      (request) async => http.Response(
        jsonEncode({
          'tag_name': tag,
          'html_url': 'https://example.org/releases/$tag',
          'assets': [
            for (final name in assets)
              {
                'name': name,
                'browser_download_url': 'https://example.org/download/$name',
              },
          ],
        }),
        200,
      ),
    );

    test('a newer release with an AppImage is offered', () async {
      final result = await http.runWithClient(
        () => AppImageUpdater(appImagePath: '/apps/Seam.AppImage').checkNow(),
        () => feed('v2.11.7', [
          'Seam-2.11.7-x86_64.AppImage',
          'Seam-2.11.7-x86_64.AppImage.zsync',
          'seam-2.11.7-linux-x86_64.tar.gz',
        ]),
      );
      expect(result, isA<UpdateAvailable>());
      result as UpdateAvailable;
      expect(result.version, '2.11.7');
      expect(
        result.downloadUrl.toString(),
        'https://example.org/download/Seam-2.11.7-x86_64.AppImage',
      );
    });

    test('the running version is up to date', () async {
      final result = await http.runWithClient(
        () => const LinuxTarballUpdater().checkNow(),
        () => feed('v2.11.6', ['seam-2.11.6-linux-x86_64.tar.gz']),
      );
      expect(result, isA<UpToDate>());
    });

    test('a release without this build\'s file is not offered', () async {
      final result = await http.runWithClient(
        () => const LinuxTarballUpdater().checkNow(),
        () => feed('v2.11.7', ['Seam-2.11.7-windows-x64-setup.exe']),
      );
      expect(result, isA<UpdateCheckFailed>());
    });

    test('a newer release with a Windows installer is offered', () async {
      final result = await http.runWithClient(
        () => const WindowsInstallerUpdater().checkNow(),
        () => feed('v2.11.7', [
          'Seam-2.11.7-windows-x64.zip',
          'Seam-2.11.7-windows-x64-setup.exe',
          'seam-2.11.7-linux-x86_64.tar.gz',
        ]),
      );
      expect(result, isA<UpdateAvailable>());
      result as UpdateAvailable;
      expect(
        result.downloadUrl.toString(),
        'https://example.org/download/Seam-2.11.7-windows-x64-setup.exe',
      );
    });
  });

  test('AppImageUpdate next to the AppImage is found', () async {
    final dir = await Directory.systemTemp.createTemp('seam-appimage-test');
    addTearDown(() => dir.delete(recursive: true));
    // Paths with the host's separator, as a directory listing gives them.
    final tool = File(p.join(dir.path, 'appimageupdatetool-x86_64.AppImage'))
      ..writeAsStringSync('');
    final updater = AppImageUpdater(
      appImagePath: p.join(dir.path, 'Seam-2.11.6-x86_64.AppImage'),
    );
    expect(updater.findTool(const ['appimageupdatetool']), tool.path);
    expect(updater.findTool(const ['no-such-updater']), isNull);
  });
}
