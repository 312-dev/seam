// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

// ignore_for_file: depend_on_referenced_packages

// Screenshots the add button's attachment panel in an open chat as it is,
// and two proposals drawn over the real chat: on a Windows width (1000) a
// menu anchored to the add button in place of the panel, and on a phone
// width (412) the panel with its actions as a compact row over a grid of
// recent photos (placeholder tiles where the embedded system photo picker
// would draw). Dark and light, to build/attach_panel/<theme>_<form>_<look>.png:
//
//   flutter test test/mockups/attach_panel_test.dart

import 'dart:io';
import 'dart:ui' as ui;

import 'package:fluffychat/config/themes.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pages/chat/attachment_panel.dart';
import 'package:fluffychat/pages/chat/chat.dart';
import 'package:fluffychat/utils/android_spell_check.dart';
import 'package:fluffychat/utils/platform_infos.dart';
import 'package:fluffychat/widgets/matrix.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:matrix/matrix.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../pages/chat_list/chat_list_fakes.dart';

const _ghost = '@imessage_drew:x';
const _seed = Color(0xFF1A5AD7);

class _Matrix extends FakeMatrix {
  _Matrix(super.fakeClient, super.prefs);

  @override
  bool get isMultiAccount => false;
}

/// What the test draws over the real chat once it is laid out.
final _proposal = ValueNotifier<Widget?>(null);

void main() {
  late FakeChatListClient client;
  late FakeChatListRoom room;

  setUpAll(() async {
    final loader = FontLoader('GoogleSansFlex');
    for (final weight in ['Regular', 'Medium']) {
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
    final iconLoader = FontLoader('MaterialIcons')
      ..addFont(Future.value(ByteData.sublistView(icons.readAsBytesSync())));
    await iconLoader.load();
  });

  setUp(() async {
    client = await setUpFakeChatList('attach panel');
    room = addFakeChat(client, '!imsg:x', 'Drew', partner: _ghost);
    room.setState(
      StrippedStateEvent(
        type: 'm.bridge',
        content: {
          'bridgebot': '@imessagebot:x',
          'protocol': {'id': 'imessage', 'displayname': 'iMessage'},
        },
        senderId: '@imessagebot:x',
        stateKey: 'net/${room.id}',
      ),
    );
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
      ..setMockMessageHandler(
        'dev.flutter.pigeon.wakelock_plus_platform_interface.WakelockPlusApi.toggle',
        (_) async =>
            const StandardMessageCodec().encodeMessage(<Object?>[null]),
      )
      ..setMockMethodCallHandler(
        const MethodChannel(AndroidSpellCheckService.channelName),
        (_) async => const <Object?>[],
      );
  });

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel(AndroidSpellCheckService.channelName),
          null,
        );
    PlatformInfos.debugOperatingSystem = null;
    _proposal.value = null;
    tearDownFakeChatList(client);
  });

  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 5; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)),
      );
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  for (final brightness in Brightness.values) {
    for (final phone in [false, true]) {
      final form = phone ? 'phone' : 'desktop';
      testWidgets('attach panel, ${brightness.name}, $form', (tester) async {
        final out = Directory('build/attach_panel')
          ..createSync(recursive: true);
        PlatformInfos.debugOperatingSystem = phone ? 'android' : 'windows';
        final size = phone ? const Size(412, 915) : const Size(1000, 700);
        tester.view.physicalSize = size * 2;
        tester.view.devicePixelRatio = 2;
        addTearDown(tester.view.reset);
        final prefs = await SharedPreferences.getInstance();
        final router = GoRouter(
          routes: [
            GoRoute(
              path: '/',
              builder: (_, _) => const Scaffold(body: Text('chat list')),
              routes: [
                GoRoute(
                  path: 'chat',
                  builder: (_, _) => ChatPage(roomId: room.id),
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
                  child: Overlay(
                    initialEntries: [
                      OverlayEntry(
                        builder: (_) => Stack(
                          children: [
                            child!,
                            ValueListenableBuilder<Widget?>(
                              valueListenable: _proposal,
                              builder: (_, proposal, _) =>
                                  proposal ?? const SizedBox.shrink(),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        router.push('/chat');
        await settle(tester);
        final chat = tester.state<ChatController>(
          find.byType(ChatPageWithRoom),
        );

        Future<void> capture(String look) async {
          final boundary = tester.renderObject<RenderRepaintBoundary>(
            find.byKey(const ValueKey('shot')),
          );
          await tester.runAsync(() async {
            final image = await boundary.toImage(pixelRatio: 2);
            final bytes = await image.toByteData(
              format: ui.ImageByteFormat.png,
            );
            image.dispose();
            File(
              '${out.path}/${brightness.name}_${form}_$look.png',
            ).writeAsBytesSync(bytes!.buffer.asUint8List());
          });
        }

        chat.sendController.text = 'Waffle House at 9?';
        chat.inputTextIsEmpty.value = false;
        await settle(tester);

        // As it is: the panel open under the composer.
        await tester.tap(find.byKey(const ValueKey('composer-attach')));
        await settle(tester);
        expect(chat.showAttachmentPanel, isTrue);
        await capture('current');

        final l10n = L10n.of(tester.element(find.byType(ChatPageWithRoom)));
        if (phone) {
          // Proposed: the same panel, its actions as a compact row over the
          // recent photos.
          final rect = tester.getRect(find.byType(AttachmentPanel));
          _proposal.value = Positioned.fromRect(
            rect: rect,
            child: _RecentPhotosPanel(l10n: l10n),
          );
          await settle(tester);
          await capture('proposed');
          // Where no embedded picker is available: buttons only. The real
          // panel's slot is kept; its height would shrink to the buttons.
          _proposal.value = Positioned.fromRect(
            rect: rect,
            child: ColoredBox(
              color: Theme.of(
                tester.element(find.byType(ChatPageWithRoom)),
              ).scaffoldBackgroundColor,
              child: _ButtonsPanel(l10n: l10n),
            ),
          );
          await settle(tester);
          await capture('fallback');
        } else {
          // Proposed: no panel; the add button opens a menu.
          chat.toggleAttachmentPanel();
          await settle(tester);
          final button = tester.getRect(
            find.byKey(const ValueKey('composer-attach')),
          );
          final menu = MenuController();
          _proposal.value = Positioned.fromRect(
            rect: button,
            child: _AttachMenu(controller: menu, l10n: l10n),
          );
          await settle(tester);
          menu.open();
          await settle(tester);
          await capture('proposed');
        }
      });
    }
  }
}

/// The add button's menu as a real [MenuAnchor], opened over the button.
class _AttachMenu extends StatelessWidget {
  final MenuController controller;
  final L10n l10n;

  const _AttachMenu({required this.controller, required this.l10n});

  @override
  Widget build(BuildContext context) => MenuAnchor(
    controller: controller,
    alignmentOffset: const Offset(0, 4),
    menuChildren: [
      MenuItemButton(
        leadingIcon: const Icon(Icons.photo_outlined),
        onPressed: () {},
        child: Text(l10n.gallery),
      ),
      MenuItemButton(
        leadingIcon: const Icon(Icons.attach_file),
        onPressed: () {},
        child: Text(l10n.files),
      ),
      MenuItemButton(
        leadingIcon: const Icon(Icons.poll_outlined),
        onPressed: () {},
        child: Text(l10n.poll),
      ),
      MenuItemButton(
        leadingIcon: const Icon(Icons.schedule_send_outlined),
        onPressed: () {},
        child: Text(l10n.scheduleMessage),
      ),
    ],
    child: const SizedBox.expand(),
  );
}

/// The phone's actions, Schedule last (gated on the homeserver, as Poll is
/// on the bridge).
List<(IconData, String)> _phoneActions(L10n l10n) => [
  (Icons.photo_library_outlined, l10n.gallery),
  (Icons.photo_camera_outlined, l10n.camera),
  (Icons.videocam_outlined, l10n.videoCamera),
  (Icons.attach_file, l10n.files),
  (Icons.location_on_outlined, l10n.location),
  (Icons.poll_outlined, l10n.poll),
  (Icons.schedule_send_outlined, l10n.schedule),
];

/// Where no embedded picker is available: the panel as it is, with
/// Schedule added, sized to its two rows of buttons.
class _ButtonsPanel extends StatelessWidget {
  final L10n l10n;

  const _ButtonsPanel({required this.l10n});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Align(
      alignment: Alignment.topCenter,
      child: Material(
        color: theme.colorScheme.surfaceContainer,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(28)),
        clipBehavior: Clip.antiAlias,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 24, 16, 16),
          child: LayoutBuilder(
            builder: (context, constraints) => Wrap(
              runSpacing: 24,
              children: [
                for (final (icon, label) in _phoneActions(l10n))
                  SizedBox(
                    width: constraints.maxWidth / 4,
                    child: Column(
                      children: [
                        Ink(
                          width: 72,
                          height: 56,
                          decoration: ShapeDecoration(
                            color: theme.colorScheme.surfaceContainerHighest,
                            shape: const StadiumBorder(),
                          ),
                          child: Icon(
                            icon,
                            size: 26,
                            color: theme.colorScheme.onSurface,
                          ),
                        ),
                        const SizedBox(height: 8),
                        Text(
                          label,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          textAlign: TextAlign.center,
                          style: theme.textTheme.bodyMedium?.copyWith(
                            color: theme.colorScheme.onSurfaceVariant,
                          ),
                        ),
                      ],
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// The phone panel proposal: the actions in one compact row, then the
/// newest photos and videos, three already picked.
class _RecentPhotosPanel extends StatelessWidget {
  final L10n l10n;

  const _RecentPhotosPanel({required this.l10n});

  static const _tiles = <(Color, Color)>[
    (Color(0xFFE8A24A), Color(0xFF8C3B1E)),
    (Color(0xFF4A90C8), Color(0xFF1C3D6B)),
    (Color(0xFF6DB37A), Color(0xFF24502D)),
    (Color(0xFFD9C9A8), Color(0xFF7A6646)),
    (Color(0xFFB65C8E), Color(0xFF4A1F3B)),
    (Color(0xFF8FA7B8), Color(0xFF34495A)),
    (Color(0xFFF2D06B), Color(0xFFB0602A)),
    (Color(0xFF5E7D5A), Color(0xFF1E2C1C)),
  ];

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final actions = _phoneActions(l10n);
    return Material(
      color: theme.colorScheme.surfaceContainer,
      borderRadius: const BorderRadius.vertical(top: Radius.circular(28)),
      clipBehavior: Clip.antiAlias,
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(8, 12, 8, 8),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                for (final (icon, label) in actions)
                  Expanded(
                    child: Column(
                      children: [
                        IconButton.filledTonal(
                          onPressed: () {},
                          icon: Icon(icon, size: 22),
                        ),
                        Text(
                          label,
                          maxLines: 2,
                          textAlign: TextAlign.center,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.labelSmall?.copyWith(
                            color: theme.colorScheme.onSurfaceVariant,
                          ),
                        ),
                      ],
                    ),
                  ),
              ],
            ),
          ),
          Expanded(
            child: GridView.count(
              crossAxisCount: 4,
              mainAxisSpacing: 2,
              crossAxisSpacing: 2,
              padding: const EdgeInsets.symmetric(horizontal: 2),
              physics: const NeverScrollableScrollPhysics(),
              children: [
                for (var i = 0; i < _tiles.length; i++)
                  _PhotoTile(
                    colors: _tiles[i],
                    picked: i == 0 ? 1 : (i == 2 ? 2 : null),
                    video: i == 3 ? '0:12' : null,
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _PhotoTile extends StatelessWidget {
  final (Color, Color) colors;
  final int? picked;
  final String? video;

  const _PhotoTile({required this.colors, this.picked, this.video});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final picked = this.picked;
    final video = this.video;
    return Stack(
      fit: StackFit.expand,
      children: [
        DecoratedBox(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: [colors.$1, colors.$2],
            ),
          ),
        ),
        if (picked != null)
          DecoratedBox(
            decoration: BoxDecoration(
              border: Border.all(color: theme.colorScheme.primary, width: 3),
            ),
          ),
        Positioned(
          top: 6,
          right: 6,
          child: Container(
            width: 22,
            height: 22,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: picked != null
                  ? theme.colorScheme.primary
                  : Colors.black.withAlpha(40),
              border: Border.all(color: Colors.white, width: 1.5),
            ),
            child: picked == null
                ? null
                : Text(
                    '$picked',
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: theme.colorScheme.onPrimary,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
          ),
        ),
        if (video != null)
          Positioned(
            left: 6,
            bottom: 4,
            child: Text(
              video,
              style: theme.textTheme.labelSmall?.copyWith(color: Colors.white),
            ),
          ),
      ],
    );
  }
}
