// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

// ignore_for_file: depend_on_referenced_packages

// Renders a chat through the real chat page on a phone, light and dark, to
// build/reaction_gap/<stage>_<theme>.png: a long message from the other
// person with a reaction and a short one after it, the same from the user,
// and a long message with a reaction followed by another long one. STAGE
// names the code being rendered (after by default); the after run puts
// before and after side by side in compare_<theme>.png when both are there.
//
//   flutter test test/mockups/reaction_gap_built_test.dart [--dart-define=STAGE=before]

import 'dart:io';
import 'dart:ui' as ui;

import 'package:fluffychat/config/setting_keys.dart';
import 'package:fluffychat/config/themes.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pages/chat/chat.dart';
import 'package:fluffychat/utils/android_spell_check.dart';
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

const _out = 'build/reaction_gap';
const _stage = String.fromEnvironment('STAGE', defaultValue: 'after');
const _seed = Color(0xFF1A5AD7);
const _shortcuts = MethodChannel('im.fluffychat.flutter_shortcuts_new');
const _partner = '@drew:x';
const _me = '@me:x';

/// The host's colour emoji font, for the reactions, if it has one this test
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
    client = await setUpFakeChatList('reaction gap');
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

  for (final brightness in Brightness.values) {
    testWidgets('$_stage ${brightness.name}', (tester) async {
      const size = Size(412, 915);
      const dpr = 2.0;
      tester.view.physicalSize = size * dpr;
      tester.view.devicePixelRatio = dpr;
      addTearDown(tester.view.reset);
      PlatformInfos.debugOperatingSystem = 'android';
      final room = addFakeChat(
        client,
        '!drew$run:x',
        'Drew Andersen',
        partner: _partner,
      );
      for (final user in [_partner, _me]) {
        room.setState(
          StrippedStateEvent(
            type: EventTypes.RoomMember,
            content: {'membership': 'join'},
            senderId: user,
            stateKey: user,
          ),
        );
      }
      final start = DateTime(2026, 12, 2, 21);
      var i = 0;
      Event message(String sender, String body) => Event(
        content: {'msgtype': 'm.text', 'body': body},
        type: EventTypes.Message,
        eventId: '\$m$run-${i++}',
        senderId: sender,
        originServerTs: start.add(Duration(minutes: i)),
        room: room,
      );
      Event reaction(Event target, String sender, String key) => Event(
        type: EventTypes.Reaction,
        content: {
          'm.relates_to': {
            'rel_type': RelationshipTypes.reaction,
            'event_id': target.eventId,
            'key': key,
          },
        },
        senderId: sender,
        eventId: '\$r$run-${i++}',
        originServerTs: start.add(Duration(minutes: i)),
        room: room,
      );
      final theirs = message(
        _partner,
        'The neighbours\' dog got out again and ran three laps of the '
        'garden before anyone caught him, then waited by the door as if '
        'nothing had happened at all',
      );
      final theirsShort = message(_partner, '*again');
      final mine = message(
        _me,
        'He did the same to us last week, straight through the flower '
        'bed and out the other side',
      );
      final mineShort = message(_me, '*twice');
      final long = message(
        _partner,
        'Next time we should leave the gate shut and put a note on it so '
        'the delivery driver remembers too',
      );
      final longAfter = message(
        _partner,
        'And maybe a little sign for the dog as well, he seems to read '
        'better than most of us do',
      );
      room.timelineEvents = [
        theirs,
        theirsShort,
        reaction(theirs, _me, '😂'),
        mine,
        mineShort,
        reaction(mine, _partner, '😂'),
        long,
        longAfter,
        reaction(long, _me, '👍'),
      ];
      room.lastEvent = longAfter;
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
      await tester.pumpAndSettle();

      final boundary = tester.renderObject<RenderRepaintBoundary>(
        find.byKey(const ValueKey('shot')),
      );
      final name = brightness.name;
      await tester.runAsync(() async {
        final image = await boundary.toImage(pixelRatio: dpr);
        final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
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
        img.compositeImage(sheet, right, dstX: left.width + 2 * gap, dstY: gap);
        File('$_out/compare_$name.png').writeAsBytesSync(img.encodePng(sheet));
      });
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 11));
    });
  }
}
