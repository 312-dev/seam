// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

// ignore_for_file: depend_on_referenced_packages, implementation_imports

// Renders mentions in the composer as built, through the real chat page of
// an iMessage group at phone width, light and dark, driven as a person
// would: a suggestion picked, Backspace on a hardware keyboard, typing, a
// tap on the mention, the send button. Frames 3, 5, 6, 7, 8 and 9 of the
// approved mockup, to build/mention_spans_built/<theme>_<frame>.png; with
// the mockup's frames copied in as mockup_<theme>_<frame>.png, each beside
// its mockup to <theme>_<frame>_side_by_side.png, and all to sheet.png:
//
//   flutter test test/mockups/mention_spans_built_test.dart

import 'dart:io';
import 'dart:ui' as ui;

import 'package:fluffychat/config/setting_keys.dart';
import 'package:fluffychat/config/themes.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pages/chat/chat.dart';
import 'package:fluffychat/pages/chat/chat_input_row.dart';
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

const _drew = '@imessage_drew:x';
const _mia = '@imessage_mia:x';
const _width = 412.0;
const _height = 915.0;
const _dpr = 2.0;

/// How much of the bottom of the screen each frame keeps: the newest
/// messages and the composer.
const _keep = 330.0;
const _caption = 44.0;

/// The frames, as the mockup numbered them, with their captions.
const _frames = [
  ('3', '3. Built: Drew picked from the suggestions'),
  ('5', '5. Built: Backspace twice, the space then "Andersen"'),
  ('6', '6. Built: Backspace again, the mention is gone'),
  ('7', '7. Built: typed after the mention'),
  ('8', '8. Built: a tap on the mention selects it'),
  ('9', '9. Built: sent, the name in bold'),
];

class _Matrix extends FakeMatrix {
  _Matrix(super.fakeClient, super.prefs);

  @override
  bool get isMultiAccount => false;
}

void main() {
  late FakeChatListClient client;
  late FakeChatListRoom room;
  final out = Directory('build/mention_spans_built');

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
    final iconLoader = FontLoader('MaterialIcons')
      ..addFont(Future.value(ByteData.sublistView(icons.readAsBytesSync())));
    await iconLoader.load();
    out.createSync(recursive: true);
  });

  setUp(() async {
    client = await setUpFakeChatList('mention spans built');
    // Typing would tell the (fake) server.
    await AppSettings.sendTypingNotifications.setItem(false);
    room = addFakeChat(client, '!squad:x', 'Squad Goals')..recordEvents = true;
    addFakeBridge(room);
    room.setMessages([
      'Who is in for Sunday?',
      'Me!',
      'Pics from the hike',
      'Love that',
    ], partner: _mia);
    for (final (id, name) in [
      (_drew, 'Drew Andersen'),
      (_mia, 'Mia Chen'),
      (client.userID!, 'Gray'),
    ]) {
      room.setState(
        StrippedStateEvent(
          type: EventTypes.RoomMember,
          content: {'membership': 'join', 'displayname': name},
          senderId: id,
          stateKey: id,
        ),
      );
    }
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMessageHandler(
          'dev.flutter.pigeon.wakelock_plus_platform_interface.WakelockPlusApi.toggle',
          (_) async =>
              const StandardMessageCodec().encodeMessage(<Object?>[null]),
        );
    EditableText.debugDeterministicCursor = true;
  });

  tearDown(() async {
    await AppSettings.sendTypingNotifications.setItem(true);
    EditableText.debugDeterministicCursor = false;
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

  final caption = ValueNotifier('');

  Future<ChatController> open(
    WidgetTester tester,
    Brightness brightness,
  ) async {
    tester.view.physicalSize = const Size(_width * _dpr, _height * _dpr);
    tester.view.devicePixelRatio = _dpr;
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
              data: FluffyThemes.buildTheme(context, brightness),
              child: Builder(
                builder: (context) => Column(
                  children: [
                    Material(
                      color: Theme.of(context).colorScheme.surfaceContainer,
                      child: SizedBox(
                        height: _caption,
                        width: double.infinity,
                        child: Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 12),
                          child: Align(
                            alignment: Alignment.centerLeft,
                            child: ValueListenableBuilder(
                              valueListenable: caption,
                              builder: (context, text, _) => Text(
                                text,
                                maxLines: 2,
                                style: Theme.of(context).textTheme.labelMedium,
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                    Expanded(child: child!),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    router.push('/chat');
    await settle(tester);
    return tester.state<ChatController>(find.byType(ChatPageWithRoom));
  }

  /// Saves the caption and the bottom of the screen as frame [frame].
  Future<void> capture(
    WidgetTester tester,
    String theme,
    (String, String) frame,
  ) async {
    caption.value = frame.$2;
    await tester.pump();
    final boundary = tester.renderObject<RenderRepaintBoundary>(
      find.byKey(const ValueKey('shot')),
    );
    await tester.runAsync(() async {
      final image = await boundary.toImage(pixelRatio: _dpr);
      final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
      image.dispose();
      final shot = img.decodePng(bytes!.buffer.asUint8List())!;
      final top = img.copyCrop(
        shot,
        x: 0,
        y: 0,
        width: shot.width,
        height: (_caption * _dpr).round(),
      );
      final bottom = img.copyCrop(
        shot,
        x: 0,
        y: shot.height - (_keep * _dpr).round(),
        width: shot.width,
        height: (_keep * _dpr).round(),
      );
      final built = img.Image(
        width: shot.width,
        height: top.height + bottom.height,
      );
      img.compositeImage(built, top);
      img.compositeImage(built, bottom, dstY: top.height);
      File(
        '${out.path}/${theme}_${frame.$1}.png',
      ).writeAsBytesSync(img.encodePng(built));
      final mockupFile = File('${out.path}/mockup_${theme}_${frame.$1}.png');
      if (!mockupFile.existsSync()) return;
      // The approved mockup's frame on the left, as built on the right.
      final mockup = img.decodePng(mockupFile.readAsBytesSync())!;
      const gap = 24;
      final pair = img.Image(
        width: mockup.width + built.width + 3 * gap,
        height:
            (mockup.height > built.height ? mockup.height : built.height) +
            2 * gap,
      );
      img.fill(pair, color: img.ColorRgb8(18, 18, 20));
      img.compositeImage(pair, mockup, dstX: gap, dstY: gap);
      img.compositeImage(pair, built, dstX: 2 * gap + mockup.width, dstY: gap);
      File(
        '${out.path}/${theme}_${frame.$1}_side_by_side.png',
      ).writeAsBytesSync(img.encodePng(pair));
    });
  }

  final field = find.descendant(
    of: find.byType(ChatComposer),
    matching: find.byType(EditableText),
  );

  Future<void> pickDrew(WidgetTester tester) async {
    await tester.enterText(field, '@dr');
    await settle(tester);
    // The suggestion, not the app bar's list of members.
    await tester.tap(
      find.textContaining('Drew Andersen', findRichText: true).first,
    );
    await settle(tester);
  }

  Future<void> backspace(WidgetTester tester) async {
    await tester.sendKeyEvent(LogicalKeyboardKey.backspace);
    await settle(tester);
  }

  for (final brightness in Brightness.values) {
    final theme = brightness.name;

    testWidgets('composer, $theme', (tester) async {
      final chat = await open(tester, brightness);
      await pickDrew(tester);
      await capture(tester, theme, _frames[0]);
      await backspace(tester);
      await backspace(tester);
      expect(chat.sendController.text, 'Drew');
      await capture(tester, theme, _frames[1]);
      await backspace(tester);
      expect(chat.sendController.text, '');
      await capture(tester, theme, _frames[2]);
      await pickDrew(tester);
      await backspace(tester);
      await backspace(tester);
      await tester.enterText(field, 'Drew see this');
      await settle(tester);
      await capture(tester, theme, _frames[3]);
      await pickDrew(tester);
      await tester.enterText(field, 'Drew Andersen see this');
      await settle(tester);
      // A tap a little way into the text, inside the mention.
      final box = tester.getRect(field);
      await tester.tapAt(Offset(box.left + 40, box.center.dy));
      await settle(tester);
      expect(
        chat.sendController.selection,
        const TextSelection(baseOffset: 0, extentOffset: 13),
      );
      await capture(tester, theme, _frames[4]);
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 11));
    });

    testWidgets('sent, $theme', (tester) async {
      await open(tester, brightness);
      await pickDrew(tester);
      await backspace(tester);
      await backspace(tester);
      await tester.enterText(field, 'Drew see this');
      await settle(tester);
      await tester.tap(find.byKey(const Key('send_button')));
      await settle(tester);
      // What went out, shown as the chat shows it once it is back.
      room.timelineEvents = [
        ...room.timelineEvents!,
        Event(
          content: room.sentEvents.single.content,
          type: EventTypes.Message,
          eventId: r'$sent',
          senderId: client.userID!,
          originServerTs: DateTime(2026),
          status: EventStatus.synced,
          room: room,
        ),
      ];
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 11));
      await open(tester, brightness);
      await capture(tester, theme, _frames[5]);
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 11));
    });
  }

  test('sheet', () {
    const gap = 24;
    final rows = [
      for (final (name, _) in _frames)
        for (final theme in ['light', 'dark'])
          File('${out.path}/${theme}_${name}_side_by_side.png'),
    ].where((file) => file.existsSync()).toList();
    if (rows.isEmpty) return;
    final images = [
      for (final file in rows) img.decodePng(file.readAsBytesSync())!,
    ];
    final width = images.map((i) => i.width).reduce((a, b) => a > b ? a : b);
    final sheet = img.Image(
      width: width + 2 * gap,
      height: images.fold(gap, (h, i) => h + i.height + gap),
    );
    img.fill(sheet, color: img.ColorRgb8(18, 18, 20));
    var y = gap;
    for (final image in images) {
      img.compositeImage(sheet, image, dstX: gap, dstY: y);
      y += image.height + gap;
    }
    File('${out.path}/sheet.png').writeAsBytesSync(img.encodePng(sheet));
  });
}
