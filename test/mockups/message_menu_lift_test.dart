// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

// ignore_for_file: depend_on_referenced_packages

// Renders a message's lifted menu on the real chat page, dark, at 200%, to
// build/message-menu-lift/<window>_<case>.png, and the chat before it opens
// to <window>_closed.png: on a Windows window of 1100 by 800 with the chat
// list beside the chat (opened by a right click), and on a 412 by 900
// Android phone (opened by a long press). The cases are a text message in
// the middle of the pane, a photo at the bottom, and one of the user's own
// messages.
//
//   flutter test test/mockups/message_menu_lift_test.dart

import 'dart:io';
import 'dart:ui' as ui;

import 'package:fluffychat/config/setting_keys.dart';
import 'package:fluffychat/config/themes.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pages/chat/chat.dart';
import 'package:fluffychat/pages/chat/events/image_bubble.dart';
import 'package:fluffychat/pages/chat_list/chat_list.dart';
import 'package:fluffychat/utils/android_spell_check.dart';
import 'package:fluffychat/utils/platform_infos.dart';
import 'package:fluffychat/widgets/layouts/two_column_layout.dart';
import 'package:fluffychat/widgets/matrix.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:matrix/matrix.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../pages/chat_list/chat_list_fakes.dart';

const _out = 'build/message-menu-lift';
const _pixelRatio = 2.0;
const _shortcuts = MethodChannel('im.fluffychat.flutter_shortcuts_new');
const _text = 'Can you bring the board games?';
const _own = 'Got it this morning';

final _photoBytes = File(
  'test/fixtures/pending_media/dog_on_deck.jpg',
).readAsBytesSync();

/// The host's colour emoji font, if it has one this test knows.
final File? _emojiFont = [
  File(r'C:\Windows\Fonts\seguiemj.ttf'),
  File('/System/Library/Fonts/Apple Color Emoji.ttc'),
  File('/usr/share/fonts/truetype/noto/NotoColorEmoji.ttf'),
].where((file) => file.existsSync()).firstOrNull;

/// Signed in, so that pictures load.
class _Client extends FakeChatListClient {
  _Client(super.clientName, {required super.database});

  @override
  bool isLogged() => true;
}

class _Matrix extends FakeMatrix {
  _Matrix(super.fakeClient, super.prefs);

  @override
  bool get isMultiAccount => false;
}

/// A photo whose file is [bytes], as if downloaded.
class _Photo extends Event {
  final Uint8List bytes;

  _Photo(
    this.bytes, {
    required super.content,
    required super.eventId,
    required super.senderId,
    required super.originServerTs,
    required super.room,
  }) : super(type: EventTypes.Message);

  @override
  Future<MatrixFile> downloadAndDecryptAttachment({
    bool getThumbnail = false,
    Future<Uint8List> Function(Uri)? downloadCallback,
    bool fromLocalStoreOnly = false,
    bool skipScanner = false,
    void Function(int)? onDownloadProgress,
  }) async =>
      MatrixImageFile(bytes: bytes, name: 'photo.jpg', mimeType: 'image/jpeg');
}

void main() {
  late _Client client;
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
    client = await setUpFakeChatList<_Client>(
      'message menu lift render',
      create: (name, database) => _Client(name, database: database),
    );
    await AppSettings.sendTypingNotifications.setItem(false);
    final chats = [
      ('!squad:x', 'Squad Goals', null, 'Harrison: Yeah you have to come'),
      ('!parla:x', 'Parla Hoelter', '@parla:x', 'Photo'),
      ('!harrison:x', 'Harrison Young', '@harrison:x', 'See you Saturday'),
      ('!mom:x', 'Mom', '@mom:x', 'Call me when you land'),
    ];
    for (final (i, (id, name, partner, last)) in chats.indexed) {
      addFakeChat(
        client,
        id,
        name,
        partner: partner,
        lastMessageTime: DateTime(2026, 12, 3 - i),
      ).setMessages([last], partner: partner ?? '@someone:x');
    }
    parla = client.getRoomById('!parla:x')! as FakeChatListRoom;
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
    final start = DateTime(2026, 12, 3, 10, 30);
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
      message(_text),
      message('Bringing snacks too', own: true),
      message(_own, own: true),
      message('Incredible live shot. Here\'s mine'),
      _Photo(
        _photoBytes,
        content: {
          'msgtype': MessageTypes.Image,
          'body': 'IMG_2041.jpg',
          'url': 'mxc://x/photo',
          'info': {'w': 576, 'h': 1024, 'mimetype': 'image/jpeg'},
        },
        eventId: r'$photo',
        senderId: '@parla:x',
        originServerTs: start.add(Duration(minutes: minute++)),
        room: parla,
      ),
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

  /// Lets the database, the timeline and the photo catch up, in real time.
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

  final windows = [
    ('desktop', const Size(1100, 800), TargetPlatform.windows),
    ('phone', const Size(412, 900), TargetPlatform.android),
  ];
  final cases = [
    ('text', find.text(_text, findRichText: true)),
    ('photo', find.byType(ImageBubble)),
    ('outgoing', find.text(_own, findRichText: true)),
  ];

  for (final (window, size, platform) in windows) {
    for (final (name, target) in cases) {
      testWidgets('${window}_$name', skip: _emojiFont == null, (tester) async {
        tester.view.physicalSize = size * _pixelRatio;
        tester.view.devicePixelRatio = _pixelRatio;
        addTearDown(tester.view.reset);
        PlatformInfos.debugOperatingSystem = platform.name;
        debugDefaultTargetPlatformOverride = platform;
        final desktop = platform == TargetPlatform.windows;
        final prefs = await SharedPreferences.getInstance();
        final router = GoRouter(
          initialLocation: desktop ? '/rooms' : '/rooms/${parla.id}',
          routes: [
            GoRoute(
              path: '/rooms',
              builder: (_, _) => desktop
                  ? TwoColumnLayout(
                      mainView: ChatList(
                        activeChat: parla.id,
                        displayNavigationRail: true,
                      ),
                      sideView: ChatPage(roomId: parla.id),
                    )
                  : const ChatList(activeChat: null),
              routes: [
                GoRoute(
                  path: ':roomid',
                  builder: (_, state) =>
                      ChatPage(roomId: state.pathParameters['roomid']!),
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
                builder: (context, child) {
                  final theme = FluffyThemes.buildTheme(
                    context,
                    Brightness.dark,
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
        await save(tester, '${window}_closed');
        if (desktop) {
          await tester.tapAt(
            tester.getCenter(target),
            buttons: kSecondaryButton,
            kind: PointerDeviceKind.mouse,
          );
        } else {
          await tester.longPress(target);
        }
        await settle(tester);
        expect(find.byKey(const ValueKey('message-menu')), findsOneWidget);
        await save(tester, '${window}_$name');

        await tester.pumpWidget(const SizedBox());
        await tester.pump(const Duration(seconds: 11));
        debugDefaultTargetPlatformOverride = null;
      });
    }
  }
}
