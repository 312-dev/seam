// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

// ignore_for_file: depend_on_referenced_packages

import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pages/chat/chat.dart';
import 'package:fluffychat/pages/chat/merged_network_menu.dart';
import 'package:fluffychat/pages/chat_list/chat_filter_menu.dart';
import 'package:fluffychat/pages/chat_list/navi_rail_item.dart';
import 'package:fluffychat/widgets/chat_settings_popup_menu.dart';
import 'package:fluffychat/widgets/matrix.dart';
import 'package:fluffychat/widgets/merged_contacts/manage_merged_contact_sheet.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../pages/chat_list/chat_list_fakes.dart';
import 'online_status_harness.dart';

final _desktop = TargetPlatformVariant.only(TargetPlatform.windows);

class _Matrix extends FakeMatrix {
  _Matrix(super.fakeClient, super.prefs);

  @override
  bool get isMultiAccount => false;
}

Finder _self(Element element) =>
    find.byElementPredicate((e) => identical(e, element));

Finder _menuPanel() => find.byWidgetPredicate(
  (w) => w.runtimeType.toString().startsWith('_PopupMenu<'),
);

/// The open menu's rows that run an action: the enabled ones.
List<Element> _actionRows() => find
    .byWidgetPredicate((w) => w is PopupMenuItem && w.enabled)
    .evaluate()
    .toList();

Color? _paintedColor(WidgetTester tester, Finder widget) => tester
    .widget<RichText>(
      find.descendant(of: widget, matching: find.byType(RichText)).first,
    )
    .text
    .style
    ?.color;

/// Expects every action row of the open menu to be [height] high and to
/// start with an [icon] square leading icon: in onSurfaceVariant, or with
/// its label in the error colour for the [destructive] labels. Returns the
/// rows' labels.
List<String> _expectRows(
  WidgetTester tester, {
  required double height,
  required double icon,
  Set<String> destructive = const {},
}) {
  final rows = _actionRows();
  expect(rows, isNotEmpty);
  final colors = Theme.of(rows.first).colorScheme;
  final labels = <String>[];
  for (final row in rows) {
    final text = find.descendant(of: _self(row), matching: find.byType(Text));
    final label = tester.widget<Text>(text.first).data!;
    labels.add(label);
    expect(tester.getSize(_self(row)).height, height, reason: label);
    final icons = find.descendant(of: _self(row), matching: find.byType(Icon));
    expect(icons, findsAtLeast(1), reason: '"$label" has no icon');
    expect(tester.getSize(icons.first), Size.square(icon), reason: label);
    final color = destructive.contains(label)
        ? colors.error
        : colors.onSurfaceVariant;
    expect(_paintedColor(tester, icons.first), color, reason: label);
    if (destructive.contains(label)) {
      expect(_paintedColor(tester, text.first), colors.error, reason: label);
    }
  }
  return labels;
}

void main() {
  group('chat list', () {
    late FakeChatListClient client;

    setUp(() async {
      client = await setUpFakeChatList('menu rows');
      addFakeChat(
        client,
        '!harrison:x',
        'Harrison Young',
        partner: '@harrison:x',
        notificationCount: 1,
        lastMessageTime: DateTime(2026, 1, 5),
      );
      addFakeChat(
        client,
        '!squad:x',
        'Squad Goals',
        lastMessageTime: DateTime(2026, 1, 4),
      );
    });

    tearDown(() => tearDownFakeChatList(client));

    Future<void> pump(WidgetTester tester, Size size) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = size;
      addTearDown(tester.view.reset);
      await pumpFakeChatList(tester, client, brightness: Brightness.dark);
    }

    testWidgets(
      'desktop: a chat\'s right-click menu has 44 dp rows, each with a '
      '20 dp icon',
      variant: _desktop,
      (tester) async {
        await pump(tester, const Size(1280, 800));
        await tester.tap(
          find.text('Harrison Young'),
          buttons: kSecondaryButton,
          kind: PointerDeviceKind.mouse,
        );
        await tester.pumpAndSettle();
        expect(
          _expectRows(
            tester,
            height: 44,
            icon: 20,
            destructive: {'Delete chat', 'Leave'},
          ),
          containsAllInOrder([
            'Pin',
            'Mute chat',
            'Archive',
            'Merge with…',
            'Delete chat',
            'Leave',
          ]),
        );
        await finishFakeChatList(tester, client);
      },
    );

    testWidgets('phone: a selected chat\'s More menu has 48 dp rows, each '
        'with a 24 dp icon', (tester) async {
      await pump(tester, const Size(412, 915));
      await tester.longPress(chatRowAvatar('Harrison Young'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('More'));
      await tester.pumpAndSettle();
      expect(
        _expectRows(tester, height: 48, icon: 24, destructive: {'Leave'}),
        containsAllInOrder([
          'Merge with…',
          'Set low priority',
          'Add tag',
          'Leave',
        ]),
      );
      await finishFakeChatList(tester, client);
    });

    testWidgets(
      'desktop: the chat filter menu has 44 dp rows with 20 dp icons',
      variant: _desktop,
      (tester) async {
        await pump(tester, const Size(1280, 800));
        await tester.tap(find.byType(ChatFilterButton));
        await tester.pumpAndSettle();
        expect(
          _expectRows(tester, height: 44, icon: 20),
          containsAllInOrder(['All chats', 'Unread', 'Mark all as read']),
        );
        await finishFakeChatList(tester, client);
      },
    );

    testWidgets(
      'desktop: a rail tile\'s menu has 44 dp rows with 20 dp icons',
      variant: _desktop,
      (tester) async {
        await pump(tester, const Size(1280, 800));
        await tester.tap(
          find.ancestor(
            of: find.byTooltip('Chats'),
            matching: find.byType(NaviRailItem),
          ),
          buttons: kSecondaryButton,
          kind: PointerDeviceKind.mouse,
        );
        await tester.pumpAndSettle();
        expect(
          _expectRows(tester, height: 44, icon: 20),
          containsAllInOrder(['Mark all as read', 'Settings', 'Left chats']),
        );
        await finishFakeChatList(tester, client);
      },
    );
  });

  group('chat', () {
    late FakeChatListClient client;
    const body = 'Can you bring the board games?';

    setUp(() async {
      client = await setUpFakeChatList('menu rows chat');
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
    }

    /// Opens a chat whose partner sent [body], on a window of [size].
    Future<void> open(WidgetTester tester, Size size) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final room = addFakeChat(client, '!parla:x', 'Parla', partner: '@p:x');
      room.setMessages([body, 'On my way'], partner: '@p:x');
      final prefs = await SharedPreferences.getInstance();
      final router = GoRouter(
        initialLocation: '/chat',
        routes: [
          GoRoute(
            path: '/chat',
            builder: (_, _) => ChatPage(roomId: room.id),
          ),
        ],
      );
      await tester.pumpWidget(
        Provider<MatrixState>.value(
          value: _Matrix(client, prefs),
          child: MaterialApp.router(
            localizationsDelegates: L10n.localizationsDelegates,
            supportedLocales: L10n.supportedLocales,
            routerConfig: router,
          ),
        ),
      );
      await settle(tester);
    }

    testWidgets(
      'desktop: a message\'s right-click menu has 44 dp rows with 20 dp '
      'icons, Report and Block in the error colour',
      variant: _desktop,
      (tester) async {
        await open(tester, const Size(1200, 900));
        await tester.tapAt(
          tester.getCenter(find.text(body)),
          buttons: kSecondaryButton,
          kind: PointerDeviceKind.mouse,
        );
        await settle(tester);
        expect(
          _expectRows(
            tester,
            height: 44,
            icon: 20,
            destructive: {'Report message', 'Block user'},
          ),
          containsAllInOrder([
            'Reply',
            'Copy to clipboard',
            'Message info',
            'Select',
          ]),
        );
      },
    );

    testWidgets('phone: a message\'s long-press menu has 48 dp rows with '
        '24 dp icons, Report and Block in the error colour', (tester) async {
      await open(tester, const Size(412, 915));
      await tester.longPress(find.text(body));
      await settle(tester);
      expect(
        _expectRows(
          tester,
          height: 48,
          icon: 24,
          destructive: {'Report message', 'Block user'},
        ),
        containsAllInOrder(['Reply', 'Message info', 'Report message']),
      );
    });

    testWidgets('phone: a selected message\'s menu has 48 dp rows with '
        '24 dp icons, Report and Block in the error colour', (tester) async {
      await open(tester, const Size(412, 915));
      // Selected from its long-press menu.
      await tester.longPress(find.text(body));
      await settle(tester);
      await tester.tap(find.text('Select'));
      await settle(tester);
      await tester.tap(
        find.byTooltip(
          MaterialLocalizations.of(
            tester.element(find.text(body)),
          ).showMenuTooltip,
        ),
      );
      await settle(tester);
      expect(
        _expectRows(
          tester,
          height: 48,
          icon: 24,
          destructive: {'Report message', 'Block user'},
        ),
        containsAllInOrder(['Message info', 'Report message']),
      );
    });
  });

  group('chat menu', () {
    late FakeChatListClient client;

    setUp(() async => client = await setUpFakeChatList('menu rows chat menu'));
    tearDown(() => tearDownFakeChatList(client));

    /// Opens the ⋮ menu of a chat's app bar.
    Future<void> open(WidgetTester tester) async {
      final room = addFakeChat(client, '!grp:x', 'Squad Goals');
      final prefs = await SharedPreferences.getInstance();
      await tester.pumpWidget(
        Provider<MatrixState>.value(
          value: FakeMatrix(client, prefs),
          child: MaterialApp(
            localizationsDelegates: L10n.localizationsDelegates,
            supportedLocales: L10n.supportedLocales,
            home: Scaffold(
              appBar: AppBar(actions: [ChatSettingsPopupMenu(room, true)]),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byType(PopupMenuButton<ChatPopupMenuActions>));
      await tester.pumpAndSettle();
    }

    for (final (platform, height, icon) in [
      (TargetPlatform.windows, 44.0, 20.0),
      (TargetPlatform.android, 48.0, 24.0),
    ]) {
      testWidgets(
        '${platform.name}: the chat\'s menu has ${height.toInt()} dp rows '
        'with ${icon.toInt()} dp icons, leaving in the error colour',
        variant: TargetPlatformVariant.only(platform),
        (tester) async {
          await open(tester);
          final l10n = L10n.of(tester.element(find.byType(Scaffold)));
          expect(
            _expectRows(
              tester,
              height: height,
              icon: icon,
              destructive: {l10n.deleteChat, l10n.leave},
            ),
            containsAllInOrder([l10n.chatDetails, l10n.search]),
          );
        },
      );
    }
  });

  group('merged contacts', () {
    late OnlineStatusFixture sam;

    setUp(() async => sam = await OnlineStatusFixture.create());
    tearDown(() => tearDownFakeChatList(sam.client));

    testWidgets('a network\'s menu in the contact sheet has an icon on '
        'every row', (tester) async {
      sam.link();
      await sam.show(tester, const ManageMergedContactSheet(contactId: 'c_1'));
      await sam.settle(tester);
      // The menu of the second network, which can move up.
      await tester.tap(
        find.byWidgetPredicate((w) => w is PopupMenuButton).last,
      );
      await tester.pumpAndSettle();
      expect(
        _expectRows(tester, height: 48, icon: 24),
        containsAllInOrder(['Chat details', 'Remove from contact']),
      );
    });

    testWidgets(
      'desktop: the network menu has two-line rows 8 dp taller than 44 dp '
      'and, opened over its anchor, ends 4 dp above the anchor\'s top',
      variant: _desktop,
      (tester) async {
        tester.view.physicalSize = const Size(800, 600);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        final anchor = GlobalKey();
        final prefs = await SharedPreferences.getInstance();
        await tester.pumpWidget(
          Provider<MatrixState>.value(
            value: _Matrix(sam.client, prefs),
            child: MaterialApp(
              localizationsDelegates: L10n.localizationsDelegates,
              supportedLocales: L10n.supportedLocales,
              home: Scaffold(
                body: Align(
                  alignment: Alignment.bottomLeft,
                  child: SizedBox(key: anchor, width: 120, height: 40),
                ),
              ),
            ),
          ),
        );
        // The localizations load first.
        await tester.pumpAndSettle();
        showMergedNetworkMenu(
          anchor.currentContext!,
          networks: [
            for (final room in [sam.imessage, sam.xbox, sam.imessage])
              MergedNetwork(room, null, room.id),
          ],
          selectedRoomId: sam.xbox.id,
        );
        await tester.pumpAndSettle();
        for (final row
            in find.byWidgetPredicate((w) => w is PopupMenuItem).evaluate()) {
          // A network's row has its address as a second line.
          expect(tester.getSize(_self(row)).height, 52);
        }
        expect(
          tester.getRect(_menuPanel()).bottom,
          moreOrLessEquals(tester.getRect(find.byKey(anchor)).top - 4),
        );
      },
    );
  });
}
