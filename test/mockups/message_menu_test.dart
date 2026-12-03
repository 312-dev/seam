// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

// ignore_for_file: depend_on_referenced_packages

// Renders a message's right-click menu in a Windows window 900 by 720 at
// 200%, dark: in a chat bridged to Messenger and in a chat with someone on
// another Matrix server, to build/message-menu/<stage>_<frame>.png. STAGE
// names the code being rendered (after by default); the after run puts
// before and after side by side in compare_<frame>.png when both are there.
//
//   flutter test test/mockups/message_menu_test.dart [--dart-define=STAGE=before]

import 'dart:io';
import 'dart:ui' as ui;

import 'package:fluffychat/config/setting_keys.dart';
import 'package:fluffychat/config/themes.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pages/chat/chat.dart';
import 'package:fluffychat/utils/android_spell_check.dart';
import 'package:fluffychat/utils/platform_infos.dart';
import 'package:fluffychat/widgets/matrix.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:image/image.dart' as img;
import 'package:material_ui/material_ui.dart';
import 'package:matrix/matrix.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../pages/chat_list/chat_list_fakes.dart';

const _out = 'build/message-menu';
const _stage = String.fromEnvironment('STAGE', defaultValue: 'after');
const _seed = Color(0xFF1A5AD7);
const _shortcuts = MethodChannel('im.fluffychat.flutter_shortcuts_new');

/// The host's colour emoji font, if it has one this test knows.
final File? _emojiFont = [
  File(r'C:\Windows\Fonts\seguiemj.ttf'),
  File('/System/Library/Fonts/Apple Color Emoji.ttc'),
  File('/usr/share/fonts/truetype/noto/NotoColorEmoji.ttf'),
].where((file) => file.existsSync()).firstOrNull;

class _Matrix extends FakeMatrix {
  _Matrix(super.fakeClient, super.prefs);

  @override
  bool get isMultiAccount => false;
}

void main() {
  late FakeChatListClient client;
  var run = 0;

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
    await (FontLoader(
          'MaterialIcons',
        )..addFont(Future.value(ByteData.sublistView(icons.readAsBytesSync()))))
        .load();
    final emoji = _emojiFont;
    if (emoji != null) {
      await (FontLoader('HostEmoji')..addFont(
            Future.value(ByteData.sublistView(emoji.readAsBytesSync())),
          ))
          .load();
    }
  });

  setUp(() async {
    client = await setUpFakeChatList('message menu render');
    run++;
    await AppSettings.sendTypingNotifications.setItem(false);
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
    await AppSettings.sendTypingNotifications.setItem(true);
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

  for (final (frame, bridged) in [('bridged', true), ('matrix', false)]) {
    const size = Size(900, 720);
    const platform = TargetPlatform.windows;
    const brightness = Brightness.dark;
    testWidgets('$_stage $frame', skip: _emojiFont == null, (tester) async {
      const dpr = 2.0;
      tester.view.physicalSize = size * dpr;
      tester.view.devicePixelRatio = dpr;
      addTearDown(tester.view.reset);
      PlatformInfos.debugOperatingSystem = platform.name;
      debugDefaultTargetPlatformOverride = platform;
      // On Messenger through its bridge, or on another Matrix server.
      final sam = bridged ? '@meta_4321:x' : '@sam:other.org';
      final room = addFakeChat(client, '!dm$run:x', 'Sam', partner: sam);
      if (bridged) addFakeBridge(room, bot: '@metabot:x', network: 'Messenger');
      for (final (user, name) in [(sam, 'Sam'), ('@me:x', 'Me')]) {
        room.setState(
          StrippedStateEvent(
            type: EventTypes.RoomMember,
            content: {'membership': 'join', 'displayname': name},
            senderId: user,
            stateKey: user,
          ),
        );
      }
      final start = DateTime(2026, 12, 2, 19, 30);
      var minute = 0;
      Event message(String id, String body, {bool own = false}) => Event(
        content: {'msgtype': MessageTypes.Text, 'body': body},
        type: EventTypes.Message,
        eventId: id,
        senderId: own ? '@me:x' : sam,
        originServerTs: start.add(Duration(minutes: minute++)),
        room: room,
      );
      final onMyWay = message(r'$onmyway', 'On my way', own: true);
      final newest = message(r'$newest', 'Leaving in five minutes', own: true);
      room.timelineEvents = [
        message(r'$coming', 'Are you still coming tonight?'),
        onMyWay,
        Event(
          type: EventTypes.Reaction,
          content: {
            'm.relates_to': {
              'rel_type': RelationshipTypes.reaction,
              'event_id': onMyWay.eventId,
              'key': '❤️',
            },
          },
          senderId: sam,
          eventId: r'$react',
          originServerTs: onMyWay.originServerTs,
          room: room,
        ),
        message(r'$great', 'Great, see you soon'),
        newest,
      ];
      room.lastEvent = newest;
      final prefs = await SharedPreferences.getInstance();
      // Opened from somewhere, so the header has its back button.
      final router = GoRouter(
        routes: [
          GoRoute(path: '/', builder: (_, _) => const SizedBox()),
          GoRoute(
            path: '/chat',
            builder: (_, _) => ChatPage(roomId: room.id),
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
              builder: (context, child) {
                final theme = FluffyThemes.buildTheme(
                  context,
                  brightness,
                  _seed,
                );
                return Theme(
                  data: theme.copyWith(
                    textTheme: theme.textTheme.apply(
                      fontFamilyFallback: const ['HostEmoji'],
                    ),
                  ),
                  child: child!,
                );
              },
            ),
          ),
        ),
      );
      router.push('/chat');
      await settle(tester);
      await tester.tapAt(
        tester.getCenter(
          find.text('Are you still coming tonight?', findRichText: true),
        ),
        buttons: kSecondaryButton,
        kind: PointerDeviceKind.mouse,
      );
      await settle(tester);

      final boundary = tester.renderObject<RenderRepaintBoundary>(
        find.byKey(const ValueKey('shot')),
      );
      final name = '${_stage}_$frame';
      await tester.runAsync(() async {
        final image = await boundary.toImage(pixelRatio: dpr);
        final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
        image.dispose();
        final shot = bytes!.buffer.asUint8List();
        File('$_out/$name.png')
          ..createSync(recursive: true)
          ..writeAsBytesSync(shot);
        final beforeFile = File('$_out/before_$frame.png');
        if (_stage != 'after' || !beforeFile.existsSync()) return;
        final left = img.decodePng(beforeFile.readAsBytesSync())!;
        final right = img.decodePng(shot)!;
        const gap = 40;
        final sheet = img.Image(
          width: left.width + right.width + 3 * gap,
          height: left.height + 2 * gap,
        );
        img.fill(sheet, color: img.ColorRgb8(52, 52, 58));
        img.compositeImage(sheet, left, dstX: gap, dstY: gap);
        img.compositeImage(sheet, right, dstX: left.width + 2 * gap, dstY: gap);
        File('$_out/compare_$frame.png').writeAsBytesSync(img.encodePng(sheet));
      });
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 11));
      debugDefaultTargetPlatformOverride = null;
    });
  }
}
