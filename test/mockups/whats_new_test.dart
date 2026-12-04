// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

// ignore_for_file: depend_on_referenced_packages

// Mockups of the proposed in-app release notes, drawn with the app's theme
// and fonts over the real chat list, to build/whats_new/:
//
//   phone_<brightness>_1_banner.png    the chat list after an update, with
//                                      the "updated" banner
//   phone_<brightness>_2_sheet.png     What's new, opened from the banner
//   phone_<brightness>_3_settings.png  Settings, About section, with the
//                                      What's new row
//   phone_<brightness>_4_update.png    a direct install's update sheet,
//                                      with the notes of each version it
//                                      brings
//   desktop_<brightness>_5_update.png  the same prompt as a dialog in the
//                                      main window on Windows or Linux
//   desktop_<brightness>_6_whats_new.png  What's new as a dialog
//
// The banner, sheet, dialog and Settings rows are drawn here, not by the
// app: they are the proposal. The chat list behind them is the real one.
//
//   flutter test test/mockups/whats_new_test.dart

import 'dart:io';
import 'dart:ui' as ui;

import 'package:fluffychat/config/setting_keys.dart';
import 'package:fluffychat/config/themes.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pages/chat/chat.dart';
import 'package:fluffychat/pages/chat_list/chat_list.dart';
import 'package:fluffychat/utils/android_spell_check.dart';
import 'package:fluffychat/utils/platform_infos.dart';
import 'package:fluffychat/widgets/layouts/two_column_layout.dart';
import 'package:fluffychat/widgets/matrix.dart';
import 'package:fluffychat/widgets/settings_list.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../pages/chat_list/chat_list_fakes.dart';
import '../pages/settings/settings_fakes.dart';

const _out = 'build/whats_new';
const _seed = Color(0xFF1A5AD7);
const _shortcuts = MethodChannel('im.fluffychat.flutter_shortcuts_new');

class _Matrix extends FakeMatrix {
  _Matrix(super.fakeClient, super.prefs);

  @override
  bool get isMultiAccount => false;
}

/// One version's entry in the release notes source.
class _Release {
  final String version;
  final String date;
  final String summary;
  final Map<String, List<String>> sections;

  const _Release(this.version, this.date, this.summary, this.sections);
}

const _v2120 = _Release(
  '2.12.0',
  'December 4, 2026',
  'Read voice messages as text, find any photo a chat has shared, and send '
      'long videos without waiting.',
  {
    'Added': [
      'Show transcript under a voice message. Transcription happens on your '
          'device.',
      'Media in chat details: every photo, video and file in the chat, by '
          'month.',
      'Add to Calendar on dates and times in messages.',
    ],
    'Improved': [
      'Long videos are compressed before they send, and keep sending with '
          'Seam in the background.',
      'Tap Edited under a message to see its earlier versions.',
    ],
    'Fixed': [
      'Copying a message leaves the chat unread.',
      'The latest message stays in view when the keyboard opens.',
    ],
  },
);

const _v2130 = _Release(
  '2.13.0',
  'December 18, 2026',
  'Reply from a notification on every platform, and choose which sounds '
      'Seam plays.',
  {
    'Added': [
      'Reply and Mark as read in notifications on Windows and Linux.',
      'Settings > Sounds: turn send, receive and reaction sounds on or off.',
    ],
    'Fixed': ['Photos shared from another app no longer send twice.'],
  },
);

/// The notes of [releases], newest first: the version and date, the
/// summary, then each section's items.
class _Notes extends StatelessWidget {
  final List<_Release> releases;
  final double inset;

  const _Notes(this.releases, {this.inset = 24});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final children = <Widget>[];
    for (final (index, release) in releases.indexed) {
      if (index > 0) {
        children.add(
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 20),
            child: Divider(height: 1, color: scheme.outlineVariant),
          ),
        );
      }
      children
        ..add(
          Text(
            'Version ${release.version}',
            style: theme.textTheme.titleMedium,
          ),
        )
        ..add(
          Text(
            release.date,
            style: theme.textTheme.bodyMedium?.copyWith(
              color: scheme.onSurfaceVariant,
            ),
          ),
        )
        ..add(const SizedBox(height: 12))
        ..add(Text(release.summary, style: theme.textTheme.bodyLarge));
      for (final section in release.sections.entries) {
        children
          ..add(const SizedBox(height: 16))
          ..add(
            Text(
              section.key,
              style: theme.textTheme.titleSmall?.copyWith(
                color: scheme.primary,
              ),
            ),
          )
          ..add(const SizedBox(height: 6));
        for (final item in section.value) {
          children.add(
            Padding(
              padding: const EdgeInsets.only(bottom: 6),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  SizedBox(
                    width: 16,
                    child: Text(
                      '•',
                      style: theme.textTheme.bodyMedium?.copyWith(
                        color: scheme.onSurfaceVariant,
                      ),
                    ),
                  ),
                  Expanded(
                    child: Text(item, style: theme.textTheme.bodyMedium),
                  ),
                ],
              ),
            ),
          );
        }
      }
    }
    return Padding(
      padding: EdgeInsets.symmetric(horizontal: inset),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: children,
      ),
    );
  }
}

/// What's new on a phone: a modal bottom sheet with a drag handle, the
/// title, the notes since the version last seen, and a link to every
/// version's notes.
class _WhatsNewSheet extends StatelessWidget {
  const _WhatsNewSheet();

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return ConstrainedBox(
      constraints: BoxConstraints(
        maxHeight: MediaQuery.sizeOf(context).height * 0.88,
      ),
      child: SingleChildScrollView(
        padding: const EdgeInsets.only(bottom: 16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(24, 0, 24, 16),
              child: Text("What's new", style: theme.textTheme.headlineSmall),
            ),
            const _Notes([_v2120]),
            const SizedBox(height: 8),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12),
              child: Align(
                alignment: AlignmentDirectional.centerStart,
                child: TextButton(
                  onPressed: () {},
                  child: const Text('Earlier versions'),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// A dialog in the shape of the About dialog: 24dp insets, at most 560
/// wide, a scrolling body and the buttons at the bottom right.
class _NotesDialog extends StatelessWidget {
  final Widget header;
  final List<_Release> releases;
  final List<Widget> actions;
  final Widget? leadingAction;

  const _NotesDialog({
    required this.header,
    required this.releases,
    required this.actions,
    this.leadingAction,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Dialog(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 560, maxHeight: 640),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(24, 24, 24, 16),
              child: header,
            ),
            Divider(height: 1, color: theme.colorScheme.outlineVariant),
            Flexible(
              child: SingleChildScrollView(
                padding: const EdgeInsets.symmetric(vertical: 20),
                child: _Notes(releases),
              ),
            ),
            Divider(height: 1, color: theme.colorScheme.outlineVariant),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 16, 24, 24),
              child: Row(
                children: [
                  ?leadingAction,
                  const Spacer(),
                  ...actions.expand(
                    (action) => [const SizedBox(width: 8), action],
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// The header of the update prompt: what is available and what is
/// installed, with the download's size.
class _UpdateHeader extends StatelessWidget {
  const _UpdateHeader();

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('Seam 2.13.0 is available', style: theme.textTheme.headlineSmall),
        const SizedBox(height: 4),
        Text(
          'You have 2.11.6. The download is 38 MB.',
          style: theme.textTheme.bodyMedium?.copyWith(
            color: theme.colorScheme.onSurfaceVariant,
          ),
        ),
      ],
    );
  }
}

/// The update prompt on a phone (the Android direct download): a modal
/// bottom sheet with the notes of every version since the installed one
/// and the three answers.
class _UpdateSheet extends StatelessWidget {
  const _UpdateSheet();

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return ConstrainedBox(
      constraints: BoxConstraints(
        maxHeight: MediaQuery.sizeOf(context).height * 0.88,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Padding(
            padding: EdgeInsets.fromLTRB(24, 0, 24, 16),
            child: _UpdateHeader(),
          ),
          Flexible(
            child: SingleChildScrollView(
              padding: const EdgeInsets.only(bottom: 16),
              child: const _Notes([_v2130, _v2120]),
            ),
          ),
          Divider(height: 1, color: theme.colorScheme.outlineVariant),
          Padding(
            padding: const EdgeInsets.fromLTRB(24, 16, 24, 16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                FilledButton(onPressed: () {}, child: const Text('Update')),
                const SizedBox(height: 8),
                Row(
                  children: [
                    Expanded(
                      child: TextButton(
                        onPressed: () {},
                        child: const Text('Skip this version'),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: TextButton(
                        onPressed: () {},
                        child: const Text('Later'),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// The end of the Settings page on a phone, scrolled to About: the real
/// rows of that section with What's new added above About.
class _SettingsAbout extends StatelessWidget {
  const _SettingsAbout();

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        leading: const BackButton(),
        title: const Text('Settings'),
      ),
      body: ListView(
        padding: const EdgeInsets.only(top: 8, bottom: 24),
        children: [
          const SettingsSectionHeader('Account'),
          SettingsGroup(
            children: [
              SettingsTile(
                leading: const Icon(Icons.devices_outlined),
                title: const Text('Devices'),
                subtitle: const Text('Signed-in devices and encryption'),
                onTap: () {},
              ),
              SettingsTile(
                leading: const Icon(Icons.switch_account_outlined),
                title: const Text('Accounts'),
                subtitle: const Text('Add or switch accounts'),
                onTap: () {},
              ),
            ],
          ),
          const SettingsSectionHeader('About'),
          SettingsGroup(
            children: [
              SettingsTile(
                leading: const Icon(Icons.dns_outlined),
                title: const Text('About example.com'),
                subtitle: const Text('Server version and features'),
                onTap: () {},
              ),
              SettingsTile(
                leading: const Icon(Icons.privacy_tip_outlined),
                title: const Text('Privacy'),
                trailing: const Icon(Icons.open_in_new_outlined),
                onTap: () {},
              ),
              SettingsTile(
                leading: const Icon(Icons.gavel_outlined),
                title: const Text('Terms of use'),
                trailing: const Icon(Icons.open_in_new_outlined),
                onTap: () {},
              ),
              SettingsTile(
                key: const ValueKey('whats-new-row'),
                leading: const Icon(Icons.new_releases_outlined),
                title: const Text("What's new"),
                subtitle: const Text('Version 2.12.0, December 4'),
                onTap: () {},
              ),
              SettingsTile(
                leading: const Icon(Icons.info_outline_rounded),
                title: const Text('About'),
                subtitle: const Text('Version, source code and licenses'),
                onTap: () {},
              ),
            ],
          ),
          const SizedBox(height: 24),
          SettingsGroup(
            children: [
              SettingsTile(
                leading: const Icon(Icons.logout_outlined),
                title: const Text('Log out'),
                onTap: () {},
              ),
            ],
          ),
        ],
      ),
    );
  }
}

enum _Shot {
  banner('phone', '1_banner'),
  sheet('phone', '2_sheet'),
  settings('phone', '3_settings'),
  update('phone', '4_update'),
  desktopUpdate('desktop', '5_update'),
  desktopWhatsNew('desktop', '6_whats_new');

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
                    builder: (_, _) => const _SettingsAbout(),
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

          if (shot != _Shot.settings) {
            final context = tester.element(find.byType(ChatList).first);
            switch (shot) {
              case _Shot.banner:
                final theme = Theme.of(context);
                ScaffoldMessenger.of(context).showMaterialBanner(
                  MaterialBanner(
                    padding: const EdgeInsetsDirectional.fromSTEB(
                      24,
                      16,
                      16,
                      4,
                    ),
                    content: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Seam was updated to 2.12.0',
                          style: theme.textTheme.titleSmall,
                        ),
                        const SizedBox(height: 2),
                        Text(
                          _v2120.summary,
                          style: theme.textTheme.bodyMedium?.copyWith(
                            color: theme.colorScheme.onSurfaceVariant,
                          ),
                        ),
                      ],
                    ),
                    actions: [
                      TextButton(onPressed: () {}, child: const Text('Close')),
                      TextButton(
                        onPressed: () {},
                        child: const Text("See what's new"),
                      ),
                    ],
                  ),
                );
              case _Shot.sheet:
                showModalBottomSheet<void>(
                  context: context,
                  showDragHandle: true,
                  isScrollControlled: true,
                  useSafeArea: true,
                  builder: (_) => const _WhatsNewSheet(),
                );
              case _Shot.update:
                showModalBottomSheet<void>(
                  context: context,
                  showDragHandle: true,
                  isScrollControlled: true,
                  useSafeArea: true,
                  builder: (_) => const _UpdateSheet(),
                );
              case _Shot.desktopUpdate:
                showDialog<void>(
                  context: context,
                  builder: (_) => _NotesDialog(
                    header: const _UpdateHeader(),
                    releases: const [_v2130, _v2120],
                    leadingAction: TextButton(
                      onPressed: () {},
                      child: const Text('Skip this version'),
                    ),
                    actions: [
                      TextButton(onPressed: () {}, child: const Text('Later')),
                      FilledButton(
                        onPressed: () {},
                        child: const Text('Install and restart'),
                      ),
                    ],
                  ),
                );
              case _Shot.desktopWhatsNew:
                showDialog<void>(
                  context: context,
                  builder: (dialogContext) => _NotesDialog(
                    header: Text(
                      "What's new",
                      style: Theme.of(dialogContext).textTheme.headlineSmall,
                    ),
                    releases: const [_v2120],
                    leadingAction: TextButton(
                      onPressed: () {},
                      child: const Text('Earlier versions'),
                    ),
                    actions: [
                      FilledButton.tonal(
                        onPressed: () {},
                        child: const Text('Done'),
                      ),
                    ],
                  ),
                );
              case _Shot.settings:
                break;
            }
            await tester.pump();
            await tester.pump(const Duration(milliseconds: 600));
            await settle(tester);
          } else {
            await tester.scrollUntilVisible(
              find.byKey(const ValueKey('whats-new-row')),
              200,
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
            File('$_out/$name.png')
              ..createSync(recursive: true)
              ..writeAsBytesSync(bytes!.buffer.asUint8List());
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
