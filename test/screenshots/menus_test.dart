// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

// ignore_for_file: depend_on_referenced_packages

// Renders the chat and message menus as the app opens them, on the real
// chat list and chat page in the dark theme, to build/menus/:
//
//   flutter test test/screenshots/menus_test.dart
//
// On a 1440x900 Windows window, the right-click menu of a chat row and of a
// message and the chat's ⋮ menu (desktop.png); on a 412x915 phone, the
// overflow menus that a long press on a chat and Select in a message's
// long-press menu lead to and the chat's ⋮ menu (phone.png); both in
// sheet.png. The open menus' measurements are printed.

import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:fluffychat/config/themes.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pages/chat/chat.dart';
import 'package:fluffychat/pages/chat_list/chat_list.dart';
import 'package:fluffychat/widgets/chat_settings_popup_menu.dart';
import 'package:fluffychat/widgets/layouts/two_column_layout.dart';
import 'package:fluffychat/widgets/matrix.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:image/image.dart' as img;
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../pages/chat_list/chat_list_fakes.dart';

final _out = Directory('build/menus');
const _pixelRatio = 2.0;
const _body = 'Can you bring the board games?';

class _Matrix extends FakeMatrix {
  _Matrix(super.fakeClient, super.prefs);

  @override
  bool get isMultiAccount => false;
}

Finder _self(Element element) =>
    find.byElementPredicate((e) => identical(e, element));

Finder _entries() => find.byWidgetPredicate((w) => w is PopupMenuEntry);

/// The open menu's panel: a popup menu's, or the action card of a message's
/// menu.
Finder _panel() => find.byWidgetPredicate(
  (w) =>
      w.runtimeType.toString().startsWith('_PopupMenu<') ||
      w.key == const ValueKey('message-menu-card'),
);

/// The PopupMenuButton around [inside].
Finder _menuButton(Finder inside) => find
    .ancestor(
      of: inside,
      matching: find.byWidgetPredicate((w) => w is PopupMenuButton),
    )
    .first;

/// Prints the open menu's rows, in logical pixels.
void _measure(WidgetTester tester, String name) {
  final panel = tester.getRect(_panel());
  String describe(Element entry) {
    final height = tester.getSize(_self(entry)).height.toStringAsFixed(0);
    if (entry.widget is PopupMenuDivider) return 'divider $height';
    final icons = find.descendant(
      of: _self(entry),
      matching: find.byType(Icon),
    );
    return icons.evaluate().isEmpty ? height : '$height+icon';
  }

  final rows = [for (final entry in _entries().evaluate()) describe(entry)];
  debugPrint(
    'MENU $name: panel ${panel.width.toStringAsFixed(0)}x'
    '${panel.height.toStringAsFixed(0)}; rows ${rows.join(', ')}',
  );
}

final _background = img.ColorRgb8(24, 24, 28);
final _ink = img.ColorRgb8(235, 235, 240);

/// [panels] side by side, each under its caption, under [title] if given.
img.Image _row(List<(String, img.Image)> panels, {String? title}) {
  const gap = 32;
  const caption = 40;
  final top = title == null ? 0 : 56;
  final sheet = img.Image(
    width: panels.fold(gap, (sum, panel) => sum + panel.$2.width + gap),
    height:
        top + caption + panels.map((p) => p.$2.height).reduce(math.max) + gap,
  );
  img.fill(sheet, color: _background);
  if (title != null) {
    img.drawString(sheet, title, font: img.arial48, x: gap, y: 4, color: _ink);
  }
  var x = gap;
  for (final (label, panel) in panels) {
    img.drawString(
      sheet,
      label,
      font: img.arial24,
      x: x,
      y: top + 4,
      color: _ink,
    );
    img.compositeImage(sheet, panel, dstX: x, dstY: top + caption);
    x += panel.width + gap;
  }
  return sheet;
}

void main() {
  late FakeChatListClient client;
  late FakeChatListRoom parla;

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
    // The reaction row needs a colour emoji font; Windows ships one.
    final emoji = File(r'C:\Windows\Fonts\seguiemj.ttf');
    if (emoji.existsSync()) {
      await (FontLoader('SegoeEmoji')..addFont(
            Future.value(ByteData.sublistView(emoji.readAsBytesSync())),
          ))
          .load();
    }
  });

  setUp(() async {
    client = await setUpFakeChatList('menus screenshots');
    final chats = [
      ('!squad:x', 'Squad Goals', null, 'Harrison: Yeah you have to come'),
      ('!parla:x', 'Parla Hoelter', '@parla:x', 'Already in the car'),
      ('!harrison:x', 'Harrison Young', '@harrison:x', 'See you Saturday'),
      ('!gray:x', 'Gray Adams', '@gray:x', 'Video 0:47'),
      ('!book:x', 'Book Club', null, 'Maya: Chapter 9 by Thursday?'),
      ('!mom:x', 'Mom', '@mom:x', 'Call me when you land'),
    ];
    for (final (i, (id, name, partner, last)) in chats.indexed) {
      addFakeChat(
        client,
        id,
        name,
        partner: partner,
        lastMessageTime: DateTime(2026, 1, 6 - i),
      ).setMessages([last], partner: partner ?? '@someone:x');
    }
    parla = client.getRoomById('!parla:x')! as FakeChatListRoom;
    parla.setMessages([
      'Are we still on for tonight?',
      'Yes! 7 at the usual place',
      _body,
      'Already in the car',
    ], partner: '@parla:x');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMessageHandler(
          'dev.flutter.pigeon.wakelock_plus_platform_interface.WakelockPlusApi.toggle',
          (_) async =>
              const StandardMessageCodec().encodeMessage(<Object?>[null]),
        );
  });

  tearDown(() => tearDownFakeChatList(client));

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
    WidgetTester tester,
    Size size, {
    required bool twoPane,
  }) async {
    tester.view.physicalSize = size * _pixelRatio;
    tester.view.devicePixelRatio = _pixelRatio;
    addTearDown(tester.view.reset);
    final prefs = await SharedPreferences.getInstance();
    final router = GoRouter(
      initialLocation: '/rooms',
      routes: [
        GoRoute(
          path: '/rooms',
          builder: (_, _) => twoPane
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

  /// [crop] of the window, as an image.
  Future<img.Image> shot(WidgetTester tester, Rect crop) async {
    final boundary = tester.renderObject<RenderRepaintBoundary>(
      find.byKey(const ValueKey('shot')),
    );
    return (await tester.runAsync(() async {
      final image = await boundary.toImage(pixelRatio: _pixelRatio);
      final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
      image.dispose();
      final full = img.decodePng(bytes!.buffer.asUint8List())!;
      final left = (crop.left * _pixelRatio).clamp(0, full.width).round();
      final top = (crop.top * _pixelRatio).clamp(0, full.height).round();
      final right = (crop.right * _pixelRatio).clamp(0, full.width).round();
      final bottom = (crop.bottom * _pixelRatio).clamp(0, full.height).round();
      return img.copyCrop(
        full,
        x: left,
        y: top,
        width: right - left,
        height: bottom - top,
      );
    }))!;
  }

  Future<void> closeMenu(WidgetTester tester) async {
    Navigator.of(tester.element(_entries().first)).pop();
    await settle(tester);
  }

  /// [panels] side by side under their captions, saved as [name].
  void save(String name, List<(String, img.Image)> panels) {
    _out.createSync(recursive: true);
    File(
      '${_out.path}/$name.png',
    ).writeAsBytesSync(img.encodePng(_row(panels)));
  }

  /// The chat's ⋮ menu, opened from its app bar, with the button above it.
  Future<img.Image> chatMenu(WidgetTester tester, String name) async {
    final button = find.byType(PopupMenuButton<ChatPopupMenuActions>);
    final rect = tester.getRect(button);
    await tester.tap(button);
    await settle(tester);
    _measure(tester, name);
    final image = await shot(
      tester,
      tester.getRect(_panel()).expandToInclude(rect).inflate(32),
    );
    await closeMenu(tester);
    return image;
  }

  testWidgets(
    'desktop: right-click menus of a chat and a message',
    variant: TargetPlatformVariant.only(TargetPlatform.windows),
    (tester) async {
      await pumpApp(tester, const Size(1440, 900), twoPane: true);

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
      _measure(tester, 'desktop chat');
      final chat = await shot(
        tester,
        tester
            .getRect(_panel())
            .expandToInclude(row.shift(const Offset(0, -72)))
            .inflate(32),
      );
      await closeMenu(tester);

      final bubble = tester.getRect(find.text(_body));
      await tester.tapAt(
        tester.getCenter(find.text(_body)),
        buttons: kSecondaryButton,
        kind: PointerDeviceKind.mouse,
      );
      await settle(tester);
      _measure(tester, 'desktop message');
      final message = await shot(
        tester,
        tester.getRect(_panel()).expandToInclude(bubble).inflate(32),
      );
      await closeMenu(tester);
      final chatMenuImage = await chatMenu(tester, 'desktop chat ⋮');
      save('desktop', [
        ('Chat, right-click', chat),
        ('Message, right-click', message),
        ('Chat, its menu', chatMenuImage),
      ]);
      await finishFakeChatList(tester, client);
    },
  );

  testWidgets('phone: overflow menus of a chat and a message', (tester) async {
    const window = Size(412, 915);
    final router = await pumpApp(tester, window, twoPane: false);
    final list = tester.state<ChatListController>(find.byType(ChatList));

    await tester.longPress(chatRowAvatar('Harrison Young'));
    await settle(tester);
    await tester.tap(_menuButton(find.byTooltip(L10n.of(list.context).more)));
    await settle(tester);
    _measure(tester, 'phone chat');
    Rect top() =>
        Rect.fromLTRB(0, 0, window.width, tester.getRect(_panel()).bottom + 96);
    final chat = await shot(tester, top());
    await closeMenu(tester);
    list.clearSelection();
    await settle(tester);

    router.push('/rooms/${parla.id}');
    await settle(tester);
    final chatMenuImage = await chatMenu(tester, 'phone chat ⋮');
    await tester.longPress(find.text(_body));
    await settle(tester);
    await tester.tap(
      find.text(L10n.of(tester.element(find.text(_body))).select),
    );
    await settle(tester);
    await tester.tap(
      _menuButton(
        find.byTooltip(
          MaterialLocalizations.of(
            tester.element(find.text(_body)),
          ).showMenuTooltip,
        ),
      ),
    );
    await settle(tester);
    _measure(tester, 'phone message');
    final message = await shot(tester, top());
    await closeMenu(tester);
    save('phone', [
      ('Chat, long press then More', chat),
      ('Message, long press, Select, then menu', message),
      ('Chat, its menu', chatMenuImage),
    ]);
    await finishFakeChatList(tester, client);
  });

  test('sheet', () {
    img.Image load(String name) =>
        img.decodePng(File('${_out.path}/$name.png').readAsBytesSync())!;
    final rows = [
      _row(title: 'Desktop (Windows, mouse): 44 dp rows, 20 dp icons', [
        ('', load('desktop')),
      ]),
      _row(title: 'Phone (touch): 48 dp rows, 24 dp icons', [
        ('', load('phone')),
      ]),
    ];
    final sheet = img.Image(
      width: rows.map((r) => r.width).reduce(math.max),
      height: rows.fold(0, (sum, r) => sum + r.height),
    );
    img.fill(sheet, color: _background);
    var y = 0;
    for (final r in rows) {
      img.compositeImage(sheet, r, dstY: y);
      y += r.height;
    }
    File('${_out.path}/sheet.png').writeAsBytesSync(img.encodePng(sheet));
  });
}
