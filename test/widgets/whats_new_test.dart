// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

// ignore_for_file: depend_on_referenced_packages

import 'dart:convert';

import 'package:fluffychat/config/setting_keys.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/utils/release_notes/release_notes.dart';
import 'package:fluffychat/utils/release_notes/whats_new.dart';
import 'package:fluffychat/utils/self_update/macos_updater.dart';
import 'package:fluffychat/utils/self_update/self_updater.dart';
import 'package:fluffychat/utils/self_update/update_prompt.dart';
import 'package:fluffychat/utils/share_sheet.dart';
import 'package:fluffychat/widgets/release_notes_view.dart';
import 'package:fluffychat/widgets/update_notes_prompt.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _changelog = '''
## [2.13.0] - 2026-12-18

Reply from a notification on every platform.

### Added

- Reply and Mark as read in notifications on desktops.

## [2.12.0] - 2026-12-04

Voice messages you can read.

### Added

- Transcripts of voice messages.

## [2.11.0] - 2026-11-01

An older release.

### Fixed

- Something older.
''';

/// What's new after an update: the banner's startup rules against the
/// stored versions, the sheet it opens, the Settings row, and the direct
/// download's update prompt.
void main() {
  Future<void> setVersion(String version, Map<String, Object> stored) async {
    SharedPreferences.setMockInitialValues(stored);
    await AppSettings.init(loadWebConfigFile: false);
    PackageInfo.setMockInitialValues(
      appName: 'Seam',
      packageName: 'dev.threeonetwo.seam',
      version: version,
      buildNumber: '1',
      buildSignature: '',
    );
    WhatsNew.debugBundled = Future.value(parseReleaseNotes(_changelog));
  }

  tearDown(() {
    WhatsNew.debugBundled = null;
    ShareSheet.active.value = false;
    SelfUpdater.debugReset();
  });

  /// The app at [location], whose page runs the startup check once built.
  Future<void> start(WidgetTester tester, {String location = '/rooms'}) async {
    final router = GoRouter(
      initialLocation: location,
      routes: [
        GoRoute(
          path: '/rooms',
          builder: (_, _) => const _Page('list'),
          routes: [
            GoRoute(path: ':roomid', builder: (_, _) => const _Page('chat')),
          ],
        ),
      ],
    );
    await tester.pumpWidget(
      MaterialApp.router(
        localizationsDelegates: L10n.localizationsDelegates,
        supportedLocales: L10n.supportedLocales,
        routerConfig: router,
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<String?> stored(String key) async =>
      (await SharedPreferences.getInstance()).getString(key);

  final banner = find.byKey(const ValueKey('whats-new-banner'));

  testWidgets('a first install shows no banner and records the version', (
    tester,
  ) async {
    await setVersion('2.13.0', {});
    await start(tester);
    expect(banner, findsNothing);
    expect(await stored(WhatsNew.versionStoreKey), '2.13.0');
  });

  testWidgets('an update shows the banner once', (tester) async {
    await setVersion('2.13.0', {WhatsNew.versionStoreKey: '2.12.0'});
    await start(tester);
    expect(banner, findsOneWidget);
    expect(find.text('Seam was updated to 2.13.0'), findsOneWidget);
    expect(
      find.text('Reply from a notification on every platform.'),
      findsOneWidget,
    );
    expect(await stored(WhatsNew.versionStoreKey), '2.13.0');

    // The next start of the same version shows nothing.
    await tester.pumpWidget(const SizedBox());
    await start(tester);
    expect(banner, findsNothing);
  });

  testWidgets('a downgrade shows no banner', (tester) async {
    await setVersion('2.12.0', {WhatsNew.versionStoreKey: '2.13.0'});
    await start(tester);
    expect(banner, findsNothing);
    expect(await stored(WhatsNew.versionStoreKey), '2.12.0');
  });

  testWidgets('no banner when the update prompt showed the notes', (
    tester,
  ) async {
    await setVersion('2.13.0', {
      WhatsNew.versionStoreKey: '2.12.0',
      WhatsNew.shownBeforeUpdateStoreKey: '2.13.0',
    });
    await start(tester);
    expect(banner, findsNothing);
    expect(await stored(WhatsNew.shownBeforeUpdateStoreKey), isNull);
  });

  testWidgets('no banner in the Mac build Sparkle updates, which shows '
      'the notes itself', (tester) async {
    await setVersion('2.13.0', {WhatsNew.versionStoreKey: '2.12.0'});
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      MacosUpdater.channel,
      (call) async => call.method == 'isAvailable' ? true : null,
    );
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        MacosUpdater.channel,
        null,
      ),
    );
    SelfUpdater.debugInstance = await MacosUpdater.create();
    await start(tester);
    expect(banner, findsNothing);
    expect(await stored(WhatsNew.versionStoreKey), '2.13.0');
  });

  testWidgets('a start into a chat waits for the next plain start', (
    tester,
  ) async {
    await setVersion('2.13.0', {WhatsNew.versionStoreKey: '2.12.0'});
    await start(tester, location: '/rooms/!a:x');
    expect(banner, findsNothing);
    expect(await stored(WhatsNew.versionStoreKey), '2.12.0');

    await tester.pumpWidget(const SizedBox());
    await start(tester);
    expect(banner, findsOneWidget);
  });

  testWidgets('a start with the share sheet up waits too', (tester) async {
    await setVersion('2.13.0', {WhatsNew.versionStoreKey: '2.12.0'});
    ShareSheet.active.value = true;
    await start(tester);
    expect(banner, findsNothing);
    expect(await stored(WhatsNew.versionStoreKey), '2.12.0');
  });

  testWidgets("See what's new opens every version skipped, then the older", (
    tester,
  ) async {
    await setVersion('2.13.0', {WhatsNew.versionStoreKey: '2.11.0'});
    await start(tester);
    await tester.tap(find.text("See what's new"));
    await tester.pumpAndSettle();
    expect(banner, findsNothing);
    expect(find.text("What's new"), findsOneWidget);
    expect(find.text('Version 2.13.0'), findsOneWidget);
    expect(find.text('Version 2.12.0'), findsOneWidget);
    expect(find.text('Version 2.11.0'), findsNothing);
    await tester.tap(find.text('Earlier versions'));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.text('Version 2.11.0'),
      200,
      scrollable: find.byType(Scrollable).last,
    );
    expect(find.text('Version 2.11.0'), findsOneWidget);
  });

  testWidgets('the Settings row shows the running version and opens all', (
    tester,
  ) async {
    await setVersion('2.12.0', {});
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: L10n.localizationsDelegates,
        supportedLocales: L10n.supportedLocales,
        home: const Scaffold(body: WhatsNewSettingsTile()),
      ),
    );
    await tester.pumpAndSettle();
    // 2.13.0 is newer than the running version, so the row names 2.12.0.
    expect(find.text('Version 2.12.0, December 4'), findsOneWidget);
    await tester.tap(find.text("What's new"));
    await tester.pumpAndSettle();
    expect(find.text('Version 2.13.0'), findsNothing);
    expect(find.text('Version 2.12.0'), findsOneWidget);
    expect(find.text('Version 2.11.0'), findsOneWidget);
  });

  group('the update prompt', () {
    Future<UpdateNotesAnswer?> prompt(
      WidgetTester tester,
      String button,
    ) async {
      UpdateNotesAnswer? answer;
      await tester.pumpWidget(
        MaterialApp(
          localizationsDelegates: L10n.localizationsDelegates,
          supportedLocales: L10n.supportedLocales,
          home: Builder(
            builder: (context) => Scaffold(
              body: TextButton(
                onPressed: () async => answer = await showUpdateNotesPrompt(
                  context,
                  installed: '2.11.0',
                  incoming: '2.13.0',
                  notes: releaseNotesBetween(
                    parseReleaseNotes(_changelog),
                    after: '2.11.0',
                    upTo: '2.13.0',
                  ),
                  action: UpdateNotesAction.update,
                  downloadBytes: 38 * 1024 * 1024,
                ),
                child: const Text('check'),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('check'));
      await tester.pumpAndSettle();
      expect(find.text('Seam 2.13.0 is available'), findsOneWidget);
      expect(find.textContaining('You have 2.11.0.'), findsOneWidget);
      expect(find.text('Version 2.13.0'), findsOneWidget);
      expect(find.text('Version 2.12.0'), findsOneWidget);
      await tester.tap(find.byKey(ValueKey(button)));
      await tester.pumpAndSettle();
      return answer;
    }

    testWidgets('Update records that the notes were read', (tester) async {
      await setVersion('2.11.0', {});
      expect(await prompt(tester, 'update-now'), UpdateNotesAnswer.update);
      expect(await stored(WhatsNew.shownBeforeUpdateStoreKey), '2.13.0');
    });

    testWidgets('askToUpdateWithNotes fetches the notes and records Skip', (
      tester,
    ) async {
      await setVersion('2.11.0', {});
      final answers = <bool>[];
      await http.runWithClient(
        () async {
          await tester.pumpWidget(
            MaterialApp(
              localizationsDelegates: L10n.localizationsDelegates,
              supportedLocales: L10n.supportedLocales,
              home: Builder(
                builder: (context) => Scaffold(
                  body: TextButton(
                    onPressed: () async => answers.add(
                      await askToUpdateWithNotes(
                        context,
                        incoming: '2.13.0',
                        inPlace: true,
                      ),
                    ),
                    child: const Text('check'),
                  ),
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();
          for (final button in ['update-skip', 'update-now']) {
            await tester.tap(find.text('check'));
            await tester.runAsync(
              () => Future<void>.delayed(const Duration(milliseconds: 50)),
            );
            await tester.pumpAndSettle();
            expect(find.text('Version 2.12.0'), findsOneWidget);
            expect(find.text('Version 2.11.0'), findsNothing);
            expect(find.text('Install and restart'), findsOneWidget);
            await tester.tap(find.byKey(ValueKey(button)));
            await tester.pumpAndSettle();
          }
        },
        () => MockClient(
          (_) async => http.Response.bytes(utf8.encode(_changelog), 200),
        ),
      );
      expect(answers, [false, true]);
      expect(await stored(UpdatePrompt.dismissedUpdateStoreKey), '2.13.0');
    });

    testWidgets('Later and Skip record nothing', (tester) async {
      await setVersion('2.11.0', {});
      expect(await prompt(tester, 'update-later'), UpdateNotesAnswer.later);
      expect(await prompt(tester, 'update-skip'), UpdateNotesAnswer.skip);
      expect(await stored(WhatsNew.shownBeforeUpdateStoreKey), isNull);
    });
  });
}

/// A page that runs the startup check once, as the chat list does after
/// its first sync.
class _Page extends StatefulWidget {
  final String name;

  const _Page(this.name);

  @override
  State<_Page> createState() => _PageState();
}

class _PageState extends State<_Page> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback(
      (_) => WhatsNew.checkAtStart(context),
    );
  }

  @override
  Widget build(BuildContext context) =>
      Scaffold(body: Center(child: Text(widget.name)));
}
