// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

// ignore_for_file: depend_on_referenced_packages

import 'package:fluffychat/config/setting_keys.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pages/archived/archived_chats.dart';
import 'package:fluffychat/pages/chat/chat.dart';
import 'package:fluffychat/pages/chat_list/chat_list_item.dart';
import 'package:fluffychat/pages/chat_list/chat_list_selection.dart';
import 'package:fluffychat/pages/chat_list/chat_list_swipe.dart';
import 'package:fluffychat/utils/chat_visibility.dart';
import 'package:fluffychat/widgets/matrix.dart';
import 'package:flutter/gestures.dart' show kSecondaryButton;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:matrix/matrix.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'chat_list_fakes.dart';

/// One account, as the chat page's composer asks.
class _Matrix extends FakeMatrix {
  _Matrix(super.fakeClient, super.prefs);

  @override
  bool get isMultiAccount => false;
}

void main() {
  late FakeChatListClient client;
  late FakeChatListRoom harrison;
  late FakeChatListRoom squad;
  late FakeChatListRoom sam;
  late GoRouter router;

  setUp(() async {
    client = await setUpFakeChatList('chat list archive test');
    for (final setting in [
      AppSettings.chatListSwipe,
      AppSettings.chatListSwipeRight,
      AppSettings.chatListSwipeLeft,
    ]) {
      await AppSettings.store.remove(setting.key);
    }
    // Harrison on Telegram, a Matrix group, and Sam on Matrix.
    harrison = addFakeChat(
      client,
      '!harrison:x',
      'Harrison Young',
      partner: '@telegram_77:x',
      lastMessageTime: DateTime(2026, 1, 5),
    );
    addFakeBridge(harrison, bot: '@telegrambot:x', network: 'Telegram');
    squad = addFakeChat(
      client,
      '!squad:x',
      'Squad Goals',
      lastMessageTime: DateTime(2026, 1, 4),
    );
    sam = addFakeChat(
      client,
      '!sam:x',
      'Sam Lee',
      partner: '@sam:x',
      lastMessageTime: DateTime(2026, 1, 3),
    );
  });

  tearDown(() {
    swipeActionsChanged.value++;
    tearDownFakeChatList(client);
  });

  Future<void> pump(WidgetTester tester) async {
    router = await pumpFakeChatList(tester, client);
  }

  /// The chat list row of [name], not its name in the Archived row.
  Finder chatRow(String name) => find.widgetWithText(ChatListItem, name);

  Future<void> finish(WidgetTester tester) =>
      finishFakeChatList(tester, client);

  /// Marks [room] archived as a sync from another device would.
  void archived(Room room) =>
      room.roomAccountData[ChatVisibility.archivedType] = BasicEvent(
        type: ChatVisibility.archivedType,
        content: {'event_id': room.lastEvent!.eventId},
      );

  /// Gives [room] a new message from its partner, as a sync does.
  Future<void> newMessage(WidgetTester tester, Room room) async {
    final event = Event(
      content: {'msgtype': 'm.text', 'body': 'Are you around?'},
      type: EventTypes.Message,
      eventId: '\$new-${room.id}',
      senderId: '@telegram_77:x',
      originServerTs: DateTime(2026, 1, 1),
      room: room,
    );
    room.lastEvent = event;
    client.onSync.add(
      SyncUpdate(
        nextBatch: 'n',
        rooms: RoomsUpdate(
          join: {
            room.id: JoinedRoomUpdate(
              timeline: TimelineUpdate(events: [event]),
            ),
          },
        ),
      ),
    );
    await tester.pump(const Duration(seconds: 2));
    await tester.pumpAndSettle();
  }

  testWidgets('an archived chat leaves the list for the Archived row, whose '
      'page puts it back', (tester) async {
    archived(sam);
    await pump(tester);
    expect(chatRow('Sam Lee'), findsNothing);
    final row = find.byKey(const ValueKey('archived-chats-row'));
    expect(
      find.descendant(of: row, matching: find.text('Archived')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: row, matching: find.text('Sam Lee')),
      findsOneWidget,
    );
    expect(find.descendant(of: row, matching: find.text('1')), findsOneWidget);

    await tester.tap(row);
    await tester.pumpAndSettle();
    expect(router.state.uri.path, '/rooms/archived');
    expect(find.byType(ArchivedChats), findsOneWidget);
    expect(
      find.text(
        'A new message brings a chat back to your chat list, history and all.',
      ),
      findsOneWidget,
    );
    await tester.drag(find.text('Sam Lee'), const Offset(-500, 0));
    await tester.pumpAndSettle();
    expect(client.roomAccountDataWrites, ['!sam:x dev.seam.archived {}']);
    expect(find.text('No archived chats'), findsOneWidget);
    await finish(tester);
  });

  testWidgets('a search still finds an archived chat', (tester) async {
    archived(sam);
    await pump(tester);
    await tester.tap(find.byTooltip('Search'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).first, 'sam');
    await tester.pumpAndSettle();
    expect(find.text('Sam Lee'), findsWidgets);
    await finish(tester);
  });

  testWidgets('swiping left archives by default, with undo', (tester) async {
    await pump(tester);
    expect(ChatSwipeAction.left, ChatSwipeAction.archive);
    await tester.drag(find.text('Sam Lee'), const Offset(-300, 0));
    await tester.pumpAndSettle();
    expect(client.roomAccountDataWrites, [
      '!sam:x dev.seam.archived {"event_id":"\$!sam:x-last"}',
    ]);
    expect(find.text('Sam Lee archived'), findsOneWidget);
    expect(chatRow('Sam Lee'), findsNothing);
    await tester.tap(find.text('Undo'));
    await tester.pumpAndSettle();
    expect(client.roomAccountDataWrites.last, '!sam:x dev.seam.archived {}');
    expect(chatRow('Sam Lee'), findsOneWidget);
    await finish(tester);
  });

  testWidgets('the archived note with its Undo goes on its own', (
    tester,
  ) async {
    await pump(tester);
    await tester.drag(find.text('Sam Lee'), const Offset(-300, 0));
    await tester.pumpAndSettle();
    expect(find.text('Sam Lee archived'), findsOneWidget);
    // A snack bar's four seconds, then its exit.
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();
    expect(find.text('Sam Lee archived'), findsNothing);
    expect(chatRow('Sam Lee'), findsNothing, reason: 'still archived');
    await finish(tester);
  });

  testWidgets('the right-click menu archives, deletes for you and leaves, '
      'the last two apart', (tester) async {
    await pump(tester);
    await tester.tap(find.text('Squad Goals'), buttons: kSecondaryButton);
    await tester.pumpAndSettle();
    final labels = [
      for (final item in tester.widgetList<PopupMenuItem>(
        find.byWidgetPredicate((w) => w is PopupMenuItem),
      ))
        tester
            .widget<Text>(
              find
                  .descendant(
                    of: find.byWidget(item),
                    matching: find.byType(Text),
                  )
                  .first,
            )
            .data,
    ];
    expect(labels.indexOf('Archive'), labels.indexOf('Mark as unread') + 1);
    expect(labels.sublist(labels.length - 2), [
      'Delete conversation',
      'Leave conversation',
    ]);
    expect(find.byType(PopupMenuDivider), findsOneWidget);

    await tester.tap(find.text('Archive'));
    await tester.pumpAndSettle();
    expect(client.roomAccountDataWrites, [
      '!squad:x dev.seam.archived {"event_id":"\$!squad:x-last"}',
    ]);
    expect(chatRow('Squad Goals'), findsNothing);
    expect(find.text('Squad Goals archived'), findsOneWidget);
    await finish(tester);
  });

  testWidgets('a long press offers Archive and Delete chat, and Leave in the '
      'overflow', (tester) async {
    await pump(tester);
    await tester.longPress(chatRowAvatar('Sam Lee'));
    await tester.pumpAndSettle();
    final bar = find.byType(ChatListSelectionBar);
    for (final tooltip in ['Archive', 'Delete conversation', 'More']) {
      expect(
        find.descendant(of: bar, matching: find.byTooltip(tooltip)),
        findsOneWidget,
        reason: tooltip,
      );
    }
    expect(
      find.descendant(of: bar, matching: find.byTooltip('Leave')),
      findsNothing,
    );
    await tester.tap(find.byTooltip('More'));
    await tester.pumpAndSettle();
    expect(find.text('Leave conversation'), findsOneWidget);
    await finish(tester);
  });

  testWidgets('Delete asks, says it is for you only, and the chat comes back '
      'with the next message', (tester) async {
    await AppSettings.chatListSwipeRight.setItem('delete');
    swipeActionsChanged.value++;
    await pump(tester);
    await tester.drag(find.text('Harrison Young'), const Offset(300, 0));
    await tester.pumpAndSettle();
    expect(find.text('Delete this chat for you?'), findsOneWidget);
    expect(
      find.text(
        'Its messages are hidden on all your devices. Others in the chat '
        'keep theirs.',
      ),
      findsOneWidget,
    );
    await tester.tap(find.text('Delete').last);
    await tester.pumpAndSettle();
    final ts = DateTime(2026, 1, 5).millisecondsSinceEpoch;
    const marker = '{"event_id":"\$!harrison:x-last","origin_server_ts":';
    expect(client.roomAccountDataWrites, [
      '!harrison:x dev.seam.cleared $marker$ts,"hidden":true}',
    ]);
    // Deleting is not leaving, and nothing goes to the bridge.
    expect(harrison.calls, isEmpty);
    expect(chatRow('Harrison Young'), findsNothing);
    // Deleted, not archived.
    expect(find.byKey(const ValueKey('archived-chats-row')), findsNothing);

    await newMessage(tester, harrison);
    expect(chatRow('Harrison Young'), findsOneWidget);
    expect(find.text('Are you around?'), findsOneWidget);
    await finish(tester);
  });

  testWidgets('an archived chat comes back with the next message', (
    tester,
  ) async {
    archived(harrison);
    await pump(tester);
    expect(chatRow('Harrison Young'), findsNothing);
    await newMessage(tester, harrison);
    expect(chatRow('Harrison Young'), findsOneWidget);
    expect(find.byKey(const ValueKey('archived-chats-row')), findsNothing);
    await finish(tester);
  });

  group('Leave', () {
    Future<void> leave(WidgetTester tester, String name) async {
      await tester.longPress(chatRowAvatar(name));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('More'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Leave conversation'));
      await tester.pumpAndSettle();
    }

    testWidgets('a bridged chat says leaving is in Seam only, and is '
        'recorded so New chat does not look the person up again', (
      tester,
    ) async {
      await pump(tester);
      await leave(tester, 'Harrison Young');
      final l10n = L10n.of(tester.element(find.byType(Dialog)));
      expect(find.text('Leave this chat?'), findsOneWidget);
      expect(
        find.text(l10n.leaveBridgedChatDescription('Telegram')),
        findsOneWidget,
      );
      await tester.tap(find.text('Leave').last);
      await tester.pumpAndSettle();
      expect(harrison.calls, ['leave']);
      final portals = LeftPortals.of(client);
      expect(portals.single.roomId, '!harrison:x');
      expect(portals.single.bot, '@telegrambot:x');
      expect(portals.single.ghost, '@telegram_77:x');
      await finish(tester);
    });

    testWidgets('a Matrix chat says the others see it', (tester) async {
      await pump(tester);
      await leave(tester, 'Sam Lee');
      expect(find.text('Leave this chat?'), findsOneWidget);
      expect(
        find.text(
          'Others in the chat will see that you left. You can still read it '
          'under Left chats.',
        ),
        findsOneWidget,
      );
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(sam.calls, isEmpty);
      expect(LeftPortals.of(client), isEmpty);
      await finish(tester);
    });
  });

  testWidgets('a deleted chat shows only what came after, under Earlier '
      'messages deleted', (tester) async {
    squad.setMessages([
      'Old plans',
      'More old plans',
      'Fresh start',
    ], end: DateTime(2026, 1, 4));
    // Deleted at "More old plans", the second of three.
    squad.roomAccountData[ChatVisibility.clearedType] = BasicEvent(
      type: ChatVisibility.clearedType,
      content: {'event_id': '\$!squad:x-1', 'hidden': false},
    );
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMessageHandler(
          'dev.flutter.pigeon.wakelock_plus_platform_interface.WakelockPlusApi.toggle',
          (_) async =>
              const StandardMessageCodec().encodeMessage(<Object?>[null]),
        );
    final prefs = await SharedPreferences.getInstance();
    await tester.pumpWidget(
      Provider<MatrixState>.value(
        value: _Matrix(client, prefs),
        child: MaterialApp.router(
          localizationsDelegates: L10n.localizationsDelegates,
          supportedLocales: L10n.supportedLocales,
          routerConfig: GoRouter(
            initialLocation: '/rooms/!squad:x',
            routes: [
              GoRoute(
                path: '/rooms/:roomid',
                builder: (_, state) =>
                    ChatPage(roomId: state.pathParameters['roomid']!),
              ),
            ],
          ),
        ),
      ),
    );
    for (var i = 0; i < 6; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)),
      );
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(find.text('Fresh start'), findsOneWidget);
    expect(find.text('More old plans'), findsNothing);
    expect(find.text('Old plans'), findsNothing);
    expect(find.text('Earlier messages deleted'), findsOneWidget);
    expect(find.text('Load more'), findsNothing);
    await finish(tester);
  });
}
