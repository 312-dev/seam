// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

// ignore_for_file: depend_on_referenced_packages

// Renders what a chat offers by its bridge's `com.beeper.room_features`, on
// the real chat page of a 412 by 900 Android phone, dark, at 200%, to
// build/bridge_features/<case>.png: the menu of one of the user's own
// messages and the attachment panel, each in a plain Matrix room and in a
// room whose bridge declares replies and reactions but no threads, edits,
// deletes, polls or locations, and the menu in a Google Messages RCS chat,
// which deletes for the user alone.
//
//   flutter test test/mockups/bridge_features_test.dart

import 'dart:io';
import 'dart:ui' as ui;

import 'package:fluffychat/config/setting_keys.dart';
import 'package:fluffychat/config/themes.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pages/chat/chat.dart';
import 'package:fluffychat/utils/android_spell_check.dart';
import 'package:fluffychat/utils/platform_infos.dart';
import 'package:fluffychat/utils/room_features.dart';
import 'package:fluffychat/widgets/app_lock.dart';
import 'package:fluffychat/widgets/matrix.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:matrix/matrix.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../pages/chat_list/chat_list_fakes.dart';
import '../utils/room_features_fixtures.dart';

const _out = 'build/bridge_features';
const _pixelRatio = 2.0;
const _size = Size(412, 900);
const _shortcuts = MethodChannel('im.fluffychat.flutter_shortcuts_new');
const _own = 'Got it this morning';

/// The sample declaration: replies and reactions, nothing else.
const _sample = <String, Object?>{'reply': 2, 'reaction': 2};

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
  late FakeChatListRoom parla;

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
    client = await setUpFakeChatList('bridge features render');
    await AppSettings.sendTypingNotifications.setItem(false);
    parla = addFakeChat(
      client,
      '!parla:x',
      'Parla Hoelter',
      partner: '@parla:x',
    );
    for (final (user, name) in [('@parla:x', 'Parla'), ('@me:x', 'Me')]) {
      parla.setState(
        StrippedStateEvent(
          type: EventTypes.RoomMember,
          content: {'membership': 'join', 'displayname': name},
          senderId: user,
          stateKey: user,
        ),
      );
    }
    // A minute apart, the last a minute ago, so that no time limit applies.
    final start = DateTime.now().subtract(const Duration(minutes: 6));
    var minute = 0;
    Event message(String body, {bool own = false}) => Event(
      content: {'msgtype': MessageTypes.Text, 'body': body},
      type: EventTypes.Message,
      eventId: '\$m$minute',
      senderId: own ? '@me:x' : '@parla:x',
      originServerTs: start.add(Duration(minutes: minute++)),
      room: parla,
    );
    parla.timelineEvents = [
      message('Are we still on for tonight?'),
      message('Yes! 7 at the usual place', own: true),
      message('Can you bring the board games?'),
      message('Bringing snacks too', own: true),
      message(_own, own: true),
    ];
    parla.lastEvent = parla.timelineEvents!.last;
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
      ..setMockMethodCallHandler(_shortcuts, (_) async => null)
      ..setMockMethodCallHandler(
        const MethodChannel('com.ryanheise.just_audio.methods'),
        (call) async => <String, Object?>{},
      );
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
    for (var i = 0; i < 8; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 60)),
      );
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  Future<void> save(WidgetTester tester, String name) async {
    final boundary = tester.renderObject<RenderRepaintBoundary>(
      find.byKey(const ValueKey('shot')),
    );
    await tester.runAsync(() async {
      final image = await boundary.toImage(pixelRatio: _pixelRatio);
      final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
      image.dispose();
      File('$_out/$name.png')
        ..createSync(recursive: true)
        ..writeAsBytesSync(bytes!.buffer.asUint8List());
    });
  }

  Future<void> open(WidgetTester tester, Map<String, Object?>? features) async {
    tester.view.physicalSize = _size * _pixelRatio;
    tester.view.devicePixelRatio = _pixelRatio;
    addTearDown(tester.view.reset);
    PlatformInfos.debugOperatingSystem = TargetPlatform.android.name;
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    if (features != null) {
      parla.setState(
        Event(
          type: RoomFeatures.eventType,
          content: features,
          eventId: r'$features',
          senderId: '@bridgebot:x',
          originServerTs: DateTime(2026, 12, 3),
          stateKey: 'fi.mau.sample://bridge',
          room: parla,
        ),
      );
    }
    final prefs = await SharedPreferences.getInstance();
    final router = GoRouter(
      initialLocation: '/rooms/${parla.id}',
      routes: [
        GoRoute(
          path: '/rooms/:roomid',
          builder: (_, state) =>
              ChatPage(roomId: state.pathParameters['roomid']!),
        ),
      ],
    );
    await tester.pumpWidget(
      RepaintBoundary(
        key: const ValueKey('shot'),
        child: Provider<AppLock>.value(
          value: AppLock(),
          child: Provider<MatrixState>.value(
            value: _Matrix(client, prefs),
            child: MaterialApp.router(
              debugShowCheckedModeBanner: false,
              localizationsDelegates: L10n.localizationsDelegates,
              supportedLocales: L10n.supportedLocales,
              routerConfig: router,
              builder: (context, child) {
                final theme = FluffyThemes.buildTheme(context, Brightness.dark);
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
      ),
    );
    await settle(tester);
  }

  Future<void> close(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 11));
    debugDefaultTargetPlatformOverride = null;
  }

  testWidgets('menu_gmessages', skip: _emojiFont == null, (tester) async {
    await open(tester, googleMessagesRcsFeatures);
    await tester.longPress(find.text(_own, findRichText: true));
    await settle(tester);
    expect(find.byKey(const ValueKey('message-menu')), findsOneWidget);
    await save(tester, 'menu_gmessages');
    await close(tester);
  });

  for (final (name, features) in [('plain', null), ('sample', _sample)]) {
    testWidgets('menu_$name', skip: _emojiFont == null, (tester) async {
      await open(tester, features);
      await tester.longPress(find.text(_own, findRichText: true));
      await settle(tester);
      expect(find.byKey(const ValueKey('message-menu')), findsOneWidget);
      await save(tester, 'menu_$name');
      await close(tester);
    });

    testWidgets('panel_$name', skip: _emojiFont == null, (tester) async {
      await open(tester, features);
      await tester.tap(find.byKey(const ValueKey('composer-attach')));
      await settle(tester);
      await save(tester, 'panel_$name');
      await close(tester);
    });
  }
}
