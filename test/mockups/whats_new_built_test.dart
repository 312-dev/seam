// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

// ignore_for_file: depend_on_referenced_packages

// Renders the in-app release notes as built, with the real banner, sheet,
// dialogs, Settings page and chat list, light and dark, to
// build/whats_new_built/:
//
//   phone_<brightness>_1_banner.png    the chat list after an update, with
//                                      the "updated" banner
//   phone_<brightness>_2_sheet.png     What's new, opened from the banner
//   phone_<brightness>_3_settings.png  Settings, scrolled to About, with
//                                      the What's new row
//   phone_<brightness>_4_update.png    a direct download's update prompt,
//                                      with the notes of each version it
//                                      brings
//   desktop_<brightness>_5_update.png  the same prompt as a dialog in the
//                                      main window on Windows or Linux
//   desktop_<brightness>_6_whats_new.png  What's new as a dialog
//   desktop_<brightness>_7_banner.png  the banner in the main window
//
// The notes are a fixed sample (2.12.0 and 2.13.0), the same as the
// approved mockups'. Where the approved mockup of the same name is in
// build/whats_new (rendered from test/mockups/whats_new_test.dart at
// d3e826a94), compare_<name>.png puts it on the left and the built frame on
// the right.
//
//   flutter test test/mockups/whats_new_built_test.dart

import 'dart:io';
import 'dart:ui' as ui;

import 'package:fluffychat/config/themes.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pages/chat/chat.dart';
import 'package:fluffychat/pages/chat_list/chat_list.dart';
import 'package:fluffychat/pages/settings/settings.dart';
import 'package:fluffychat/utils/android_spell_check.dart';
import 'package:fluffychat/utils/platform_infos.dart';
import 'package:fluffychat/utils/release_notes/release_notes.dart';
import 'package:fluffychat/utils/release_notes/whats_new.dart';
import 'package:fluffychat/widgets/layouts/two_column_layout.dart';
import 'package:fluffychat/widgets/matrix.dart';
import 'package:fluffychat/widgets/release_notes_view.dart';
import 'package:fluffychat/widgets/update_notes_prompt.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:image/image.dart' as img;
import 'package:material_ui/material_ui.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../pages/chat_list/chat_list_fakes.dart';
import '../pages/settings/settings_fakes.dart';

const _out = 'build/whats_new_built';
const _mockups = 'build/whats_new';
const _seed = Color(0xFF1A5AD7);
const _shortcuts = MethodChannel('im.fluffychat.flutter_shortcuts_new');

/// A next version in the style of docs/release-notes-style.md, above the
/// real CHANGELOG.md from 2.12.0 down, so the sheet shows the 2.12.0 entry
/// exactly as it ships.
final _sample = '''
## [2.13.0] - 2026-12-18

Reply from a notification, and choose which sounds Seam plays.

### Added

- **Reply from notifications.** Reply or mark a chat as read without
  opening Seam, on your phone and your computer.
- **Your sounds, your way.** Turn send, receive and reaction sounds on or
  off in Settings.

### Fixed

- Photos shared from another app send once.

${_shipped()}''';

/// CHANGELOG.md from the 2.12.0 entry down.
String _shipped() {
  final text = File('CHANGELOG.md').readAsStringSync().replaceAll('\r\n', '\n');
  return text.substring(text.indexOf('## [2.12.0]'));
}

class _Matrix extends FakeMatrix {
  _Matrix(super.fakeClient, super.prefs);

  @override
  bool get isMultiAccount => false;
}

enum _Shot {
  banner('phone', '1_banner'),
  sheet('phone', '2_sheet'),
  settings('phone', '3_settings'),
  update('phone', '4_update'),
  desktopUpdate('desktop', '5_update'),
  desktopWhatsNew('desktop', '6_whats_new'),
  desktopBanner('desktop', '7_banner');

  final String device;
  final String file;

  const _Shot(this.device, this.file);

  bool get desktop => device == 'desktop';
  Size get size => desktop ? const Size(1300, 820) : const Size(412, 900);
}

void main() {
  late FakeSettingsClient client;

  setUpAll(() async {
    final loader = FontLoader('GoogleSansFlex');
    for (final weight in ['Regular', 'Medium', 'SemiBold', 'Bold']) {
      final file = File(
        'assets/fonts/google_sans_flex/GoogleSansFlex-$weight.ttf',
      );
      loader.addFont(
        Future.value(ByteData.sublistView(file.readAsBytesSync())),
      );
    }
    await loader.load();
    final icons = File(
      '${File(Platform.resolvedExecutable).parent.parent.parent.path}'
      '/material_fonts/MaterialIcons-Regular.otf',
    );
    expect(icons.existsSync(), isTrue, reason: icons.path);
    await (FontLoader(
          'MaterialIcons',
        )..addFont(Future.value(ByteData.sublistView(icons.readAsBytesSync()))))
        .load();
  });

  setUp(() async {
    client = await setUpFakeSettings('whats new');
    PackageInfo.setMockInitialValues(
      appName: 'Seam',
      packageName: 'dev.threeonetwo.seam',
      version: '2.12.0',
      buildNumber: '3600',
      buildSignature: '',
    );
    WhatsNew.debugBundled = Future.value(parseReleaseNotes(_sample));
    final now = DateTime.now();
    final drew = addFakeChat(
      client,
      '!drew:x',
      'Drew Andersen',
      partner: '@imessage_drew:x',
      lastMessageTime: now,
    );
    addFakeBridge(drew);
    drew.setMessages(
      [
        'Are we still on for Saturday?',
        'Yes! Kizuki on Clark at 7',
        'Perfect, I will book it',
        'Bring the umbrella, it is pouring',
        'Ha, will do',
      ],
      partner: '@imessage_drew:x',
      end: now,
    );
    for (final (id, name, minutes, preview) in [
      ('!mia:x', 'Mia Chen', 4, 'Can you send me the photos from Saturday'),
      ('!squad:x', 'Squad Goals', 9, 'Who is in for Sunday brunch?'),
      ('!jordan:x', 'Jordan Lee', 30, 'Running 10 late, save me a seat'),
      ('!sam:x', 'Sam Rivera', 75, 'Thanks for coming last night!'),
      ('!run:x', 'Saturday Morning Run Club', 190, 'Route for this week'),
      ('!ana:x', 'Ana Ortiz', 260, 'Happy birthday!!'),
      ('!ben:x', 'Ben Walsh', 400, 'Sounds good'),
    ]) {
      final partner = '@imessage_${name.split(' ').first.toLowerCase()}:x';
      final room = addFakeChat(
        client,
        id,
        name,
        partner: partner,
        lastMessageTime: now.subtract(Duration(minutes: minutes)),
      );
      addFakeBridge(room);
      room.setMessages(
        [preview],
        partner: partner,
        end: now.subtract(Duration(minutes: minutes)),
      );
    }
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
      ..setMockMessageHandler(
        'dev.flutter.pigeon.wakelock_plus_platform_interface.WakelockPlusApi.toggle',
        (_) async =>
            const StandardMessageCodec().encodeMessage(<Object?>[null]),
      )
      ..setMockMethodCallHandler(
        const MethodChannel(AndroidSpellCheckService.channelName),
        (_) async => const <Object?>[],
      )
      ..setMockMethodCallHandler(_shortcuts, (_) async => null);
  });

  tearDown(() async {
    WhatsNew.debugBundled = null;
    PlatformInfos.debugOperatingSystem = null;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
      ..setMockMethodCallHandler(
        const MethodChannel(AndroidSpellCheckService.channelName),
        null,
      )
      ..setMockMethodCallHandler(_shortcuts, null);
    tearDownFakeChatList(client);
  });

  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 6; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)),
      );
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  for (final brightness in Brightness.values) {
    for (final shot in _Shot.values) {
      testWidgets(
        '${shot.device} ${brightness.name} ${shot.file}',
        (tester) async {
          const dpr = 2.0;
          tester.view.physicalSize = shot.size * dpr;
          tester.view.devicePixelRatio = dpr;
          addTearDown(tester.view.reset);
          debugDisableShadows = false;
          PlatformInfos.debugOperatingSystem = shot.desktop
              ? 'windows'
              : 'android';
          final prefs = await SharedPreferences.getInstance();
          final router = GoRouter(
            initialLocation: switch (shot) {
              _Shot.settings => '/rooms/settings',
              _ when shot.desktop => '/rooms/!drew:x',
              _ => '/rooms',
            },
            routes: [
              GoRoute(
                path: '/rooms',
                builder: (_, _) => const ChatList(activeChat: null),
                routes: [
                  GoRoute(
                    path: 'settings',
                    builder: (_, _) => const Settings(),
                  ),
                  GoRoute(
                    path: ':roomid',
                    builder: (_, state) => TwoColumnLayout(
                      mainView: ChatList(
                        activeChat: state.pathParameters['roomid'],
                        displayNavigationRail: true,
                      ),
                      sideView: ChatPage(
                        roomId: state.pathParameters['roomid']!,
                      ),
                    ),
                  ),
                ],
              ),
            ],
          );
          await tester.pumpWidget(
            RepaintBoundary(
              key: const ValueKey('shot'),
              child: Provider<MatrixState>.value(
                value: _Matrix(client, prefs),
                child: MaterialApp.router(
                  debugShowCheckedModeBanner: false,
                  localizationsDelegates: L10n.localizationsDelegates,
                  supportedLocales: L10n.supportedLocales,
                  routerConfig: router,
                  builder: (context, child) => Theme(
                    data: FluffyThemes.buildTheme(context, brightness, _seed),
                    child: child!,
                  ),
                ),
              ),
            ),
          );
          await settle(tester);
          await settle(tester);

          final notes = parseReleaseNotes(_sample);
          final v2120 = notes.where((n) => n.version == '2.12.0').toList();
          if (shot != _Shot.settings) {
            final context = tester.element(find.byType(ChatList).first);
            switch (shot) {
              case _Shot.banner || _Shot.desktopBanner:
                WhatsNew.showBanner(context, '2.12.0', v2120);
              case _Shot.sheet || _Shot.desktopWhatsNew:
                showReleaseNotes(context, notes: v2120, showEarlier: true);
              case _Shot.update || _Shot.desktopUpdate:
                showUpdateNotesPrompt(
                  context,
                  installed: '2.11.6',
                  incoming: '2.13.0',
                  notes: releaseNotesBetween(
                    notes,
                    after: '2.11.6',
                    upTo: '2.13.0',
                  ),
                  action: shot.desktop
                      ? UpdateNotesAction.installAndRestart
                      : UpdateNotesAction.update,
                  downloadBytes: 38 * 1024 * 1024,
                );
              case _Shot.settings:
                break;
            }
            await tester.pump();
            await tester.pump(const Duration(milliseconds: 600));
            await settle(tester);
            if (shot == _Shot.sheet || shot == _Shot.desktopWhatsNew) {
              _expectApprovedLayout(tester, v2120.single);
            }
          } else {
            await tester.scrollUntilVisible(
              find.byKey(const ValueKey('whats-new-row')),
              200,
              scrollable: find.byType(Scrollable).first,
            );
            await settle(tester);
          }

          final boundary = tester.renderObject<RenderRepaintBoundary>(
            find.byKey(const ValueKey('shot')),
          );
          final name = '${shot.device}_${brightness.name}_${shot.file}';
          await tester.runAsync(() async {
            final image = await boundary.toImage(pixelRatio: dpr);
            final bytes = await image.toByteData(
              format: ui.ImageByteFormat.png,
            );
            image.dispose();
            final built = bytes!.buffer.asUint8List();
            File('$_out/$name.png')
              ..createSync(recursive: true)
              ..writeAsBytesSync(built);
            final mockup = File('$_mockups/$name.png');
            if (!mockup.existsSync()) return;
            final left = img.decodePng(mockup.readAsBytesSync())!;
            final right = img.decodePng(built)!;
            const gap = 40;
            final sheet = img.Image(
              width: left.width + right.width + 3 * gap,
              height: left.height + 2 * gap,
            );
            img.fill(sheet, color: img.ColorRgb8(18, 18, 20));
            img.compositeImage(sheet, left, dstX: gap, dstY: gap);
            img.compositeImage(
              sheet,
              right,
              dstX: left.width + 2 * gap,
              dstY: gap,
            );
            File(
              '$_out/compare_$name.png',
            ).writeAsBytesSync(img.encodePng(sheet));
          });
          await tester.pumpWidget(const SizedBox());
          await tester.pump(const Duration(seconds: 11));
          debugDisableShadows = true;
        },
        variant: TargetPlatformVariant.only(
          shot.desktop ? TargetPlatform.windows : TargetPlatform.android,
        ),
      );
    }
  }
}

/// The approved What's new layout, checked on the real 2.12.0 entry: the
/// title, then the version, date and summary, then Added, Improved and
/// Fixed in order, every item under its own section with its lead-in in
/// bold, all at the sheet's 24 inset.
void _expectApprovedLayout(WidgetTester tester, ReleaseNote note) {
  double top(Finder finder) => tester.getTopLeft(finder.first).dy;
  final title = find.text("What's new");
  final version = find.text('Version ${note.version}');
  final summary = find.text(note.summary);
  for (final finder in [title, version, summary]) {
    expect(finder, findsOneWidget);
  }
  expect(top(title), lessThan(top(version)));
  expect(top(version), lessThan(top(summary)));
  final sheetLeft = tester.getTopLeft(find.byType(ReleaseNotesList)).dx;
  expect(tester.getTopLeft(version).dx - sheetLeft, 24);

  var previous = top(summary);
  for (final section in note.sections) {
    final heading = find.text(section.title);
    expect(heading, findsOneWidget);
    expect(top(heading), greaterThan(previous));
    previous = top(heading);
    for (final item in section.items) {
      final line = find.byWidgetPredicate(
        (widget) =>
            widget is RichText && widget.text.toPlainText() == item.plain,
      );
      expect(line, findsOneWidget, reason: item.plain);
      expect(top(line), greaterThan(previous));
      previous = top(line);
      // Text.rich wraps the item's spans in one carrying the default
      // style, so the leaves are collected rather than read off the top.
      final spans = <TextSpan>[];
      tester.widget<RichText>(line).text.visitChildren((span) {
        if (span is TextSpan && span.text != null) spans.add(span);
        return true;
      });
      final lead = item.lead;
      if (lead == null) {
        expect(spans, hasLength(1));
      } else {
        expect(spans.first.text, '$lead ');
        expect(spans.first.style?.fontWeight, FontWeight.w600);
      }
    }
  }
}
