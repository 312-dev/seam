// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

// ignore_for_file: depend_on_referenced_packages

// Renders a group chat through the real chat page, light and dark, to
// build/timeline_width/<stage>_<theme>_<window>.png:
//
//   desktop  the main window at 1378 by 900 at 200%, the chat list at 380:
//            a chat card 910 wide
//   wide     a wide monitor, 2268 by 1000 at 100%: a chat card 1800 wide
//   phone    an Android phone, 412 by 915 at 200%
//
// with someone joining, messages both ways, a reaction, one message
// selected and Sam typing. STAGE names the code being rendered (after by
// default); the after run puts before and after side by side in
// compare_<theme>_<window>.png when both are there, and fails when a phone
// frame differs from before by a single pixel.
//
//   flutter test test/mockups/timeline_width_test.dart [--dart-define=STAGE=before]

import 'dart:io';
import 'dart:ui' as ui;

import 'package:fluffychat/config/setting_keys.dart';
import 'package:fluffychat/config/themes.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pages/chat/chat.dart';
import 'package:fluffychat/utils/android_spell_check.dart';
import 'package:fluffychat/utils/platform_infos.dart';
import 'package:fluffychat/widgets/layouts/two_column_layout.dart';
import 'package:fluffychat/widgets/matrix.dart';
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

const _out = 'build/timeline_width';
const _stage = String.fromEnvironment('STAGE', defaultValue: 'after');
const _seed = Color(0xFF1A5AD7);
const _shortcuts = MethodChannel('im.fluffychat.flutter_shortcuts_new');

/// The host's colour emoji font, for the reaction, if it has one this test
/// knows.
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

enum _Window {
  desktop(Size(1378, 900), 2, 'windows'),
  wide(Size(2268, 1000), 1, 'windows'),
  phone(Size(412, 915), 2, 'android');

  final Size size;
  final double dpr;
  final String os;

  const _Window(this.size, this.dpr, this.os);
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
    client = await setUpFakeChatList('timeline width');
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
    await AppSettings.store.remove(AppSettings.chatListWidth.key);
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
    for (final window in _Window.values) {
      testWidgets('$_stage ${brightness.name} ${window.name}', (tester) async {
        tester.view.physicalSize = window.size * window.dpr;
        tester.view.devicePixelRatio = window.dpr;
        addTearDown(tester.view.reset);
        PlatformInfos.debugOperatingSystem = window.os;
        await AppSettings.chatListWidth.setItem(380);
        final room = addFakeChat(client, '!grp$run:x', 'Squad Goals');
        room.setMessages([
          'Pizza or tacos?',
          'Tacos, obviously',
          'I will book the place by the river',
          'Perfect, see you there',
        ], partner: '@sam:x');
        final messages = room.timelineEvents!;
        room.timelineEvents = [
          Event(
            type: EventTypes.RoomMember,
            content: {'membership': 'join', 'displayname': 'Jordan'},
            senderId: '@jordan:x',
            stateKey: '@jordan:x',
            eventId: '\$join$run',
            originServerTs: messages.first.originServerTs.subtract(
              const Duration(minutes: 1),
            ),
            room: room,
          ),
          ...messages,
          Event(
            type: EventTypes.Reaction,
            content: {
              'm.relates_to': {
                'rel_type': RelationshipTypes.reaction,
                'event_id': messages[1].eventId,
                'key': '👍',
              },
            },
            senderId: '@sam:x',
            eventId: '\$react$run',
            originServerTs: messages.last.originServerTs,
            room: room,
          ),
        ];
        room.ephemerals['m.typing'] = BasicEvent(
          type: 'm.typing',
          content: {
            'user_ids': ['@sam:x'],
          },
        );
        final prefs = await SharedPreferences.getInstance();
        final router = GoRouter(
          routes: [
            GoRoute(
              path: '/',
              builder: (_, _) => window == _Window.phone
                  ? ChatPage(roomId: room.id)
                  : TwoColumnLayout(
                      mainView: const SizedBox.expand(),
                      sideView: ChatPage(roomId: room.id),
                    ),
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
        await settle(tester);
        final chat = tester.state<ChatController>(
          find.byType(ChatPageWithRoom),
        );
        chat.onSelectMessage(messages[2]);
        await settle(tester);

        final boundary = tester.renderObject<RenderRepaintBoundary>(
          find.byKey(const ValueKey('shot')),
        );
        final name = '${brightness.name}_${window.name}';
        img.Image? before;
        img.Image? after;
        await tester.runAsync(() async {
          final image = await boundary.toImage(pixelRatio: window.dpr);
          final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
          image.dispose();
          final shot = bytes!.buffer.asUint8List();
          File('$_out/${_stage}_$name.png')
            ..createSync(recursive: true)
            ..writeAsBytesSync(shot);
          final beforeFile = File('$_out/before_$name.png');
          if (_stage != 'after' || !beforeFile.existsSync()) return;
          before = img.decodePng(beforeFile.readAsBytesSync())!;
          after = img.decodePng(shot)!;
          final left = before!;
          final right = after!;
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
        if (window == _Window.phone && before != null) {
          // A phone is narrower than the column the chat was held to, so
          // nothing about it may change.
          var differing = 0;
          for (final pixel in after!) {
            if (pixel != before!.getPixel(pixel.x, pixel.y)) differing++;
          }
          expect(differing, 0, reason: 'pixels that differ on a phone');
        }
        await tester.pumpWidget(const SizedBox());
        await tester.pump(const Duration(seconds: 11));
      });
    }
  }
}
