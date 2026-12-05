// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

// ignore_for_file: depend_on_referenced_packages

// Renders Archive, Delete and Leave for chats as built, in the dark theme,
// to PNG files under OUT (build/archive_delete_leave_built by default):
//
//   flutter test test/mockups/archive_delete_leave_built_test.dart [--dart-define=OUT=<dir>]
//
// Every frame is the app's own screen driven by gestures and taps: a swipe
// held mid-way, the Archived row and page, the delete confirmation, a
// deleted chat back with a new message, the long-press bar and its
// overflow, the right-click menu on Windows, the Leave confirmations and
// Settings > Chat > Swipe actions. A phone is 412x915 at a device pixel
// ratio of 2.625, a Windows window 1440x900 at 2. The last test lays the
// frames out as sheet.png.

import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:fluffychat/config/setting_keys.dart';
import 'package:fluffychat/config/themes.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pages/archived/archived_chats.dart';
import 'package:fluffychat/pages/chat/chat.dart';
import 'package:fluffychat/pages/chat_list/chat_list.dart';
import 'package:fluffychat/pages/chat_list/chat_list_swipe.dart';
import 'package:fluffychat/pages/settings_chat/settings_swipe_actions.dart';
import 'package:fluffychat/utils/chat_visibility.dart';
import 'package:fluffychat/widgets/layouts/two_column_layout.dart';
import 'package:fluffychat/widgets/matrix.dart';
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

const _out = String.fromEnvironment(
  'OUT',
  defaultValue: 'build/archive_delete_leave_built',
);
const _phone = Size(412, 915);
const _phoneDpr = 2.625;
const _desktop = Size(1440, 900);
const _desktopDpr = 2.0;

/// A chat of the fake account: (room ID, name, partner of a one-to-one
/// chat, bridged network, unread count, newest message, minutes ago). A
/// group's newest message names its sender before a colon.
typedef _Chat = (String, String, String?, String?, int, String, int);

class _Matrix extends FakeMatrix {
  _Matrix(super.fakeClient, super.prefs);

  @override
  bool get isMultiAccount => false;
}

Finder _popupItems() => find.byWidgetPredicate((w) => w is PopupMenuItem);

Finder _menuPanel() => find.byWidgetPredicate(
  (w) => w.runtimeType.toString().startsWith('_PopupMenu<'),
);

void main() {
  late FakeChatListClient client;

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
    // The icon font ships with the Flutter SDK, beside the test engine.
    final icons = File(
      '${File(Platform.resolvedExecutable).parent.parent.parent.path}'
      '/material_fonts/MaterialIcons-Regular.otf',
    );
    expect(icons.existsSync(), isTrue, reason: icons.path);
    await (FontLoader(
          'MaterialIcons',
        )..addFont(Future.value(ByteData.sublistView(icons.readAsBytesSync()))))
        .load();
    final emoji = File(r'C:\Windows\Fonts\seguiemj.ttf');
    if (emoji.existsSync()) {
      await (FontLoader('SegoeEmoji')..addFont(
            Future.value(ByteData.sublistView(emoji.readAsBytesSync())),
          ))
          .load();
    }
  });

  setUp(() async {
    client = await setUpFakeChatList('archive delete leave built');
    for (final setting in [
      AppSettings.chatListSwipe,
      AppSettings.chatListSwipeRight,
      AppSettings.chatListSwipeLeft,
    ]) {
      await AppSettings.store.remove(setting.key);
    }
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMessageHandler(
          'dev.flutter.pigeon.wakelock_plus_platform_interface.WakelockPlusApi.toggle',
          (_) async =>
              const StandardMessageCodec().encodeMessage(<Object?>[null]),
        );
  });

  tearDown(() {
    swipeActionsChanged.value++;
    tearDownFakeChatList(client);
  });

  final now = DateTime.now();

  final listChats = <_Chat>[
    (
      '!parla:x',
      'Parla Hoelter',
      '@parla:x',
      'iMessage',
      1,
      'Already in the car',
      2,
    ),
    (
      '!squad:x',
      'Squad Goals',
      null,
      null,
      3,
      'Harrison: Yeah you have to come',
      14,
    ),
    (
      '!harrison:x',
      'Harrison Young',
      '@telegram_77:x',
      'Telegram',
      0,
      'See you Saturday',
      38,
    ),
    ('!mom:x', 'Mom', '@mom:x', null, 0, 'Call me when you land', 65),
    (
      '!book:x',
      'Book Club',
      null,
      null,
      0,
      'Maya: Chapter 9 by Thursday?',
      190,
    ),
    ('!gray:x', 'Gray Adams', '@gray:x', null, 0, 'Video 0:47', 300),
    (
      '!jordan:x',
      'Jordan Lee',
      '@jordan:x',
      'WhatsApp',
      0,
      'Sounds good, see you there',
      1500,
    ),
    (
      '!climb:x',
      'Climbing Crew',
      null,
      null,
      0,
      'Sam: Tuesday 7pm at Movement',
      2900,
    ),
    (
      '!priya:x',
      'Priya Nair',
      '@priya:x',
      'Google Messages',
      0,
      'Thanks again!',
      4400,
    ),
  ];

  final archivedChats = <_Chat>[
    (
      '!dentist:x',
      'Dentist Office',
      '@dentist:x',
      'Google Messages',
      0,
      'Reminder: cleaning Tue 3 PM. Reply C to confirm',
      600,
    ),
    (
      '!lease:x',
      'Lease Renewal',
      null,
      null,
      0,
      'Leasing Office: Your renewal offer is attached',
      3000,
    ),
    (
      '!fantasy:x',
      'Fantasy League',
      null,
      null,
      0,
      'Commissioner: Trade deadline is Friday',
      8000,
    ),
  ];

  /// Adds [chats] to the account, archived when [archived].
  void seed(List<_Chat> chats, {bool archived = false}) {
    for (final (id, name, partner, network, unread, last, ago) in chats) {
      final room = addFakeChat(
        client,
        id,
        name,
        partner: partner,
        notificationCount: unread,
      );
      var sender = partner ?? '@someone:x';
      var body = last;
      if (partner == null && last.contains(': ')) {
        final senderName = last.substring(0, last.indexOf(': '));
        body = last.substring(senderName.length + 2);
        sender = '@${senderName.toLowerCase().replaceAll(' ', '')}:x';
        room.setState(
          StrippedStateEvent(
            type: EventTypes.RoomMember,
            content: {'membership': 'join', 'displayname': senderName},
            senderId: sender,
            stateKey: sender,
          ),
        );
      }
      room.setMessages(
        [body],
        partner: sender,
        end: now.subtract(Duration(minutes: ago)),
      );
      if (network != null) {
        addFakeBridge(
          room,
          bot: '@${network.toLowerCase().replaceAll(' ', '')}bot:x',
          network: network,
        );
      }
      if (archived) {
        room.roomAccountData[ChatVisibility.archivedType] = BasicEvent(
          type: ChatVisibility.archivedType,
          content: {'event_id': room.lastEvent!.eventId},
        );
      }
    }
  }

  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 6; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)),
      );
      await tester.pump(const Duration(milliseconds: 100));
    }
    await tester.pump(const Duration(seconds: 1));
  }

  Future<GoRouter> pumpApp(
    WidgetTester tester, {
    Size size = _phone,
    double dpr = _phoneDpr,
    String? twoPaneChat,
  }) async {
    tester.view.physicalSize = size * dpr;
    tester.view.devicePixelRatio = dpr;
    addTearDown(tester.view.reset);
    final prefs = await SharedPreferences.getInstance();
    final router = GoRouter(
      initialLocation: '/rooms',
      routes: [
        GoRoute(
          path: '/rooms',
          builder: (_, _) => twoPaneChat != null
              ? TwoColumnLayout(
                  mainView: ChatList(
                    activeChat: twoPaneChat,
                    displayNavigationRail: true,
                  ),
                  sideView: ChatPage(roomId: twoPaneChat),
                )
              : const ChatList(activeChat: null),
          routes: [
            GoRoute(path: 'archived', builder: (_, _) => const ArchivedChats()),
            GoRoute(
              path: 'swipe-settings',
              builder: (_, _) => const SettingsSwipeActions(),
            ),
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
              final theme = FluffyThemes.buildTheme(context, Brightness.dark);
              return Theme(
                data: theme.copyWith(
                  textTheme: theme.textTheme.apply(
                    fontFamilyFallback: const ['SegoeEmoji'],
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
    return router;
  }

  /// Saves the window, or [crop] of it, to `<_out>/<name>.png`.
  Future<void> shot(
    WidgetTester tester,
    String name, {
    double dpr = _phoneDpr,
    Rect? crop,
  }) async {
    final boundary = tester.renderObject<RenderRepaintBoundary>(
      find.byKey(const ValueKey('shot')),
    );
    await tester.runAsync(() async {
      final image = await boundary.toImage(pixelRatio: dpr);
      final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
      image.dispose();
      var full = img.decodePng(bytes!.buffer.asUint8List())!;
      if (crop != null) {
        final px = Rect.fromLTRB(
          (crop.left * dpr).clamp(0, full.width).toDouble(),
          (crop.top * dpr).clamp(0, full.height).toDouble(),
          (crop.right * dpr).clamp(0, full.width).toDouble(),
          (crop.bottom * dpr).clamp(0, full.height).toDouble(),
        );
        full = img.copyCrop(
          full,
          x: px.left.round(),
          y: px.top.round(),
          width: px.width.round(),
          height: px.height.round(),
        );
      }
      File('$_out/$name.png')
        ..createSync(recursive: true)
        ..writeAsBytesSync(img.encodePng(full));
    });
  }

  /// Holds a touch on the row of [name] moved [dx] sideways, past the
  /// threshold, and returns the gesture still down.
  Future<TestGesture> holdSwipe(
    WidgetTester tester,
    String name,
    double dx,
  ) async {
    final gesture = await tester.startGesture(
      tester.getCenter(find.text(name).first),
      kind: PointerDeviceKind.touch,
    );
    for (var i = 1; i <= 10; i++) {
      await gesture.moveBy(Offset(dx / 10, 0));
      await tester.pump(const Duration(milliseconds: 16));
    }
    await tester.pump(const Duration(milliseconds: 300));
    return gesture;
  }

  Future<void> finish(WidgetTester tester) =>
      finishFakeChatList(tester, client);

  testWidgets('1: swipe left to archive', (tester) async {
    seed(listChats);
    await pumpApp(tester);
    final gesture = await holdSwipe(tester, 'Book Club', -170);
    await shot(tester, '1_swipe_archive');
    await gesture.moveBy(const Offset(170, 0));
    await gesture.up();
    await settle(tester);
    await finish(tester);
  });

  testWidgets('2: the chat list with the Archived row', (tester) async {
    seed(listChats);
    seed(archivedChats, archived: true);
    await pumpApp(tester);
    await shot(tester, '2_list_archived_row');
    await finish(tester);
  });

  testWidgets('3: the Archived page, a row swiped to Unarchive', (
    tester,
  ) async {
    seed(listChats);
    seed(archivedChats, archived: true);
    final router = await pumpApp(tester);
    router.push('/rooms/archived');
    await settle(tester);
    final gesture = await holdSwipe(tester, 'Lease Renewal', -170);
    await shot(tester, '3_archived_list');
    await gesture.moveBy(const Offset(170, 0));
    await gesture.up();
    await settle(tester);
    await finish(tester);
  });

  testWidgets('4: swipe right to delete, and its confirmation', (tester) async {
    await AppSettings.chatListSwipeRight.setItem('delete');
    seed(listChats);
    await pumpApp(tester);
    final gesture = await holdSwipe(tester, 'Harrison Young', 170);
    await shot(tester, '4a_swipe_delete');
    await gesture.up();
    await settle(tester);
    await shot(tester, '4b_delete_confirm');
    await tester.tap(find.text('Cancel'));
    await settle(tester);
    await finish(tester);
  });

  testWidgets('5: a deleted chat back with a new message', (tester) async {
    seed([
      (
        '!harrison:x',
        'Harrison Young',
        '@telegram_77:x',
        'Telegram',
        1,
        'Are you around this weekend?',
        1,
      ),
      for (final chat in listChats)
        if (chat.$1 != '!harrison:x') chat,
    ]);
    final harrison = client.getRoomById('!harrison:x')! as FakeChatListRoom;
    // Deleted at "See you Saturday", then the new message came.
    harrison.setMessages(
      ['See you Saturday', 'Ok!', 'Are you around this weekend?'],
      partner: '@telegram_77:x',
      end: now.subtract(const Duration(minutes: 1)),
    );
    harrison.roomAccountData[ChatVisibility.clearedType] = BasicEvent(
      type: ChatVisibility.clearedType,
      content: {'event_id': '\$!harrison:x-1', 'hidden': false},
    );
    final router = await pumpApp(tester);
    await shot(tester, '5a_deleted_back_list');
    router.push('/rooms/!harrison:x');
    await settle(tester);
    await shot(tester, '5b_deleted_back_chat');
    await finish(tester);
  });

  testWidgets('6: phone, the chat selected and its overflow', (tester) async {
    seed(listChats);
    await pumpApp(tester);
    await tester.longPress(find.text('Harrison Young'));
    await settle(tester);
    await shot(tester, '6a_phone_selected');
    await tester.tap(find.byTooltip('More'));
    await settle(tester);
    await shot(tester, '6b_phone_overflow');
    Navigator.of(tester.element(_popupItems().first)).pop();
    await settle(tester);
    await finish(tester);
  });

  testWidgets(
    '7: desktop, the right-click menu of a chat',
    variant: TargetPlatformVariant.only(TargetPlatform.windows),
    (tester) async {
      seed(listChats);
      await pumpApp(
        tester,
        size: _desktop,
        dpr: _desktopDpr,
        twoPaneChat: '!parla:x',
      );
      final row = tester.getRect(
        find
            .ancestor(
              of: find.text('Harrison Young'),
              matching: find.byType(InkWell),
            )
            .first,
      );
      await tester.tapAt(
        tester.getCenter(find.text('Harrison Young')),
        buttons: kSecondaryButton,
        kind: PointerDeviceKind.mouse,
      );
      await settle(tester);
      final panel = tester.getRect(_menuPanel());
      await shot(
        tester,
        '7_desktop_menu',
        dpr: _desktopDpr,
        crop: Rect.fromLTRB(
          row.left - 32,
          row.top - row.height - 9,
          panel.right + 32,
          panel.bottom + 32,
        ),
      );
      Navigator.of(tester.element(_popupItems().first)).pop();
      await settle(tester);
      await finish(tester);
    },
  );

  testWidgets('8: the Leave confirmations', (tester) async {
    seed(listChats);
    await pumpApp(tester);
    for (final (name, file) in [
      ('Harrison Young', '8a_leave_bridged'),
      ('Book Club', '8b_leave_matrix'),
    ]) {
      await tester.longPress(find.text(name));
      await settle(tester);
      await tester.tap(find.byTooltip('More'));
      await settle(tester);
      await tester.tap(find.text('Leave conversation'));
      await settle(tester);
      await shot(tester, file);
      await tester.tap(find.text('Cancel'));
      await settle(tester);
      await tester.tap(find.byTooltip('Clear selection'));
      await settle(tester);
    }
    await finish(tester);
  });

  testWidgets('9: Settings > Chat > Swipe actions', (tester) async {
    seed(listChats);
    final router = await pumpApp(tester);
    router.push('/rooms/swipe-settings');
    await settle(tester);
    await shot(tester, '9a_settings_swipe');
    await tester.tap(find.text('Swipe left').last);
    await settle(tester);
    await shot(tester, '9b_settings_swipe_picker');
    await finish(tester);
  });

  test('sheet', () {
    img.Image load(String name) =>
        img.decodePng(File('$_out/$name.png').readAsBytesSync())!;
    final background = img.ColorRgb8(24, 24, 28);
    final ink = img.ColorRgb8(235, 235, 240);
    const gap = 32;
    const caption = 40;

    img.Image half(img.Image image) =>
        img.copyResize(image, width: image.width ~/ 2);

    /// [panels] side by side, each under its caption.
    img.Image row(List<(String, img.Image)> panels, String title) {
      const top = 56;
      final width = panels.fold(gap, (sum, p) => sum + p.$2.width + gap);
      final height =
          top + caption + panels.map((p) => p.$2.height).reduce(math.max) + gap;
      final sheet = img.Image(width: width, height: height);
      img.fill(sheet, color: background);
      img.drawString(sheet, title, font: img.arial48, x: gap, y: 4, color: ink);
      var x = gap;
      for (final (label, panel) in panels) {
        img.drawString(
          sheet,
          label,
          font: img.arial24,
          x: x,
          y: top + 4,
          color: ink,
        );
        img.compositeImage(sheet, panel, dstX: x, dstY: top + caption);
        x += panel.width + gap;
      }
      return sheet;
    }

    final rows = [
      row([
        ('1. Swipe left: Archive', half(load('1_swipe_archive'))),
        ('2. Archived row on top', half(load('2_list_archived_row'))),
        ('3. Archived page', half(load('3_archived_list'))),
        ('Settings: Swipe actions', half(load('9a_settings_swipe'))),
        ('Settings: left swipe picker', half(load('9b_settings_swipe_picker'))),
      ], 'Archive, as built'),
      row([
        ('4. Swipe right: Delete', half(load('4a_swipe_delete'))),
        ('4. Its confirmation', half(load('4b_delete_confirm'))),
        ('5. Back on a new message', half(load('5a_deleted_back_list'))),
        ('5. Only what came after', half(load('5b_deleted_back_chat'))),
      ], 'Delete for you, as built'),
      row([
        ('6. Long press: bar', half(load('6a_phone_selected'))),
        ('6. Long press: overflow', half(load('6b_phone_overflow'))),
        ('8. Leave, bridged chat', half(load('8a_leave_bridged'))),
        ('8. Leave, Matrix room', half(load('8b_leave_matrix'))),
      ], 'Menus and Leave, as built'),
      row([
        ('7. Right-click', load('7_desktop_menu')),
      ], 'Desktop right-click, as built'),
    ];
    final sheet = img.Image(
      width: rows.map((r) => r.width).reduce(math.max),
      height: rows.fold(0, (sum, r) => sum + r.height),
    );
    img.fill(sheet, color: background);
    var y = 0;
    for (final r in rows) {
      img.compositeImage(sheet, r, dstY: y);
      y += r.height;
    }
    File('$_out/sheet.png').writeAsBytesSync(img.encodePng(sheet));
  });
}
