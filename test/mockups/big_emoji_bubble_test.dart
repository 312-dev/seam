// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

// ignore_for_file: depend_on_referenced_packages

// Renders messages that are one big emoji through the real chat page on an
// Android phone (412 by 915 at 200%), light and dark, to
// build/emoji-renders/<stage>_<theme>_<frame>.png:
//
//   matrix     a plain Matrix group: one emoji from Sam, one of the user's
//              with a reaction, and two emoji from Sam
//   reply      a reply of one emoji each way
//   bridged    the matrix chat bridged to iMessage, the user's bubbles in
//              the network's colour, the user's emoji selected by a long
//              press
//   highlight  the plain chat just after it jumped to the user's emoji, as
//              from a search result or a tap on a reply
//
// STAGE names the code being rendered (after by default). The after run
// puts before and after side by side in compare_<theme>_<frame>.png when
// both are there. The emoji are drawn in the host's own colour emoji font;
// without one the test is skipped, as it would show empty boxes.
//
//   flutter test test/mockups/big_emoji_bubble_test.dart [--dart-define=STAGE=before]

import 'dart:io';
import 'dart:ui' as ui;

import 'package:fluffychat/config/setting_keys.dart';
import 'package:fluffychat/config/themes.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pages/chat/chat.dart';
import 'package:fluffychat/utils/android_spell_check.dart';
import 'package:fluffychat/utils/merged_contacts/network_colors.dart';
import 'package:fluffychat/utils/platform_infos.dart';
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

const _out = 'build/emoji-renders';
const _stage = String.fromEnvironment('STAGE', defaultValue: 'after');
const _seed = Color(0xFF1A5AD7);
const _shortcuts = MethodChannel('im.fluffychat.flutter_shortcuts_new');

/// The iMessage blue, as picked for the network.
const _iMessageBlue = Color(0xFF2196F3);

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

enum _Frame { matrix, reply, bridged, highlight }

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
    client = await setUpFakeChatList('big emoji bubble');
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
    await NetworkColors.pick('imessage', null);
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
    for (final frame in _Frame.values) {
      testWidgets(
        '$_stage ${brightness.name} ${frame.name}',
        skip: _emojiFont == null,
        (tester) async {
          const size = Size(412, 915);
          const dpr = 2.0;
          tester.view.physicalSize = size * dpr;
          tester.view.devicePixelRatio = dpr;
          addTearDown(tester.view.reset);
          PlatformInfos.debugOperatingSystem = 'android';
          final room = addFakeChat(client, '!grp$run:x', 'Squad Goals');
          if (frame == _Frame.bridged) {
            addFakeBridge(room);
            await NetworkColors.pick('imessage', _iMessageBlue);
          }
          // Members known, so the bubbles do not read them from the
          // database.
          for (final (user, name) in [('@sam:x', 'Sam'), ('@me:x', 'Me')]) {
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
          Event message(
            String id,
            String body, {
            bool own = false,
            String? replyTo,
          }) => Event(
            content: {
              'msgtype': MessageTypes.Text,
              'body': body,
              if (replyTo != null)
                'm.relates_to': {
                  'm.in_reply_to': {'event_id': replyTo},
                },
            },
            type: EventTypes.Message,
            eventId: id,
            senderId: own ? '@me:x' : '@sam:x',
            originServerTs: start.add(Duration(minutes: minute++)),
            room: room,
          );
          final score = message(r'$score', 'Did you see the final score?');
          final shocked = message(r'$shocked', '😱');
          final unreal = message(r'$unreal', 'Unreal', own: true);
          final fire = message(r'$fire', '🔥', own: true);
          final both = message(r'$both', '🙌🙌');
          room.timelineEvents = frame == _Frame.reply
              ? [
                  score,
                  unreal,
                  message(r'$laugh', '😂', own: true, replyTo: score.eventId),
                  message(r'$hundred', '💯', replyTo: unreal.eventId),
                ]
              : [
                  score,
                  shocked,
                  unreal,
                  fire,
                  Event(
                    type: EventTypes.Reaction,
                    content: {
                      'm.relates_to': {
                        'rel_type': RelationshipTypes.reaction,
                        'event_id': fire.eventId,
                        'key': '❤️',
                      },
                    },
                    senderId: '@sam:x',
                    eventId: r'$react',
                    originServerTs: fire.originServerTs,
                    room: room,
                  ),
                  both,
                ];
          room.lastEvent = room.timelineEvents!.last;
          final prefs = await SharedPreferences.getInstance();
          final router = GoRouter(
            routes: [
              GoRoute(
                path: '/',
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
          await settle(tester);
          final chat = tester.state<ChatController>(
            find.byType(ChatPageWithRoom),
          );
          switch (frame) {
            case _Frame.matrix || _Frame.reply:
              break;
            case _Frame.bridged:
              chat.onSelectMessage(fire);
              await settle(tester);
            case _Frame.highlight:
              chat.scrollToEventId(fire.eventId);
              // Into the flash's hold at its brightest.
              for (var i = 0; i < 4; i++) {
                await tester.runAsync(
                  () => Future<void>.delayed(const Duration(milliseconds: 50)),
                );
                await tester.pump(const Duration(milliseconds: 100));
              }
          }

          final boundary = tester.renderObject<RenderRepaintBoundary>(
            find.byKey(const ValueKey('shot')),
          );
          final name = '${brightness.name}_${frame.name}';
          await tester.runAsync(() async {
            final image = await boundary.toImage(pixelRatio: dpr);
            final bytes = await image.toByteData(
              format: ui.ImageByteFormat.png,
            );
            image.dispose();
            final shot = bytes!.buffer.asUint8List();
            File('$_out/${_stage}_$name.png')
              ..createSync(recursive: true)
              ..writeAsBytesSync(shot);
            final beforeFile = File('$_out/before_$name.png');
            if (_stage != 'after' || !beforeFile.existsSync()) return;
            final left = img.decodePng(beforeFile.readAsBytesSync())!;
            final right = img.decodePng(shot)!;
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
        },
      );
    }
  }
}
