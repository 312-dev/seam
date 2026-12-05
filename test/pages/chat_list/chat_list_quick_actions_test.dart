// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

// ignore_for_file: depend_on_referenced_packages, deprecated_member_use

import 'dart:async';

import 'package:fluffychat/config/setting_keys.dart';
import 'package:fluffychat/pages/chat_list/chat_list.dart';
import 'package:fluffychat/pages/chat_list/chat_list_item.dart';
import 'package:fluffychat/pages/chat_list/chat_list_selection.dart';
import 'package:fluffychat/utils/optimistic.dart';
import 'package:fluffychat/utils/quick_actions.dart';
import 'package:fluffychat/widgets/future_loading_dialog.dart';
import 'package:flutter/gestures.dart' show PointerDeviceKind, kSecondaryButton;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:matrix/matrix.dart';

import 'chat_list_fakes.dart';

/// The chat list's quick actions show at once and send behind: no loading
/// dialog, the row changes before the server answers, and a refusal puts
/// the row back with a snack bar saying what failed.
void main() {
  late FakeChatListClient client;
  late Map<String, FakeChatListRoom> rooms;

  setUp(() async {
    client = await setUpFakeChatList('chat list quick actions test');
    for (final setting in [
      AppSettings.chatListSwipe,
      AppSettings.chatListSwipeRight,
      AppSettings.chatListSwipeLeft,
    ]) {
      await AppSettings.store.remove(setting.key);
    }
    rooms = {
      for (final (id, name, time, unread) in [
        ('!harrison:x', 'Harrison Young', 5, 0),
        ('!squad:x', 'Squad Goals', 4, 2),
        ('!sam:x', 'Sam Lee', 3, 0),
      ])
        id: addFakeChat(
          client,
          id,
          name,
          partner: '@p$time:x',
          notificationCount: unread,
          lastMessageTime: DateTime(2026, 1, time),
        ),
    };
    addFakeSpace(client, '!imsg:x', 'iMessage', ['!harrison:x', '!sam:x']);
  });

  tearDown(() => tearDownFakeChatList(client));

  /// A wide window, so the rail shows too.
  Future<void> pump(WidgetTester tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1280, 800);
    addTearDown(tester.view.reset);
    await pumpFakeChatList(tester, client);
  }

  /// Lets every request still waiting through, then tears the list down.
  Future<void> finish(WidgetTester tester) async {
    for (final answer in client.answers) {
      if (!answer.isCompleted) answer.complete();
    }
    await tester.pumpAndSettle();
    await finishFakeChatList(tester, client);
  }

  /// A slow server: the next [count] requests wait for the test to answer.
  List<Completer<void>> holdRequests([int count = 1]) {
    final held = [for (var i = 0; i < count; i++) Completer<void>()];
    client.answers.addAll(held);
    return held;
  }

  /// Frames for half a second: past the loading dialog's 300 ms delay, and
  /// well short of the chat list's one second rebuild after a sync.
  Future<void> moment(WidgetTester tester) async {
    for (var i = 0; i < 5; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  Finder loader() => find.byWidgetPredicate((w) => w is LoadingDialog);

  Finder row(String name) =>
      find.ancestor(of: find.text(name), matching: find.byType(ChatListItem));

  Finder rowIcon(String name, IconData icon) =>
      find.descendant(of: row(name), matching: find.byIcon(icon));

  /// The larger avatars of the pinned row, which pinned chats move to.
  Finder pinnedAvatars() => find.byWidgetPredicate(
    (widget) => widget is SelectableAvatar && widget.size == 76,
  );

  /// Harrison's row's muted icon.
  Finder muted() => rowIcon('Harrison Young', Icons.notifications_off_outlined);

  bool bold(WidgetTester tester, String name) =>
      tester.widget<Text>(find.text(name)).style?.fontWeight == FontWeight.w700;

  Future<void> selectAndTap(
    WidgetTester tester,
    String name,
    String tooltip,
  ) async {
    await tester.longPress(chatRowAvatar(name));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip(tooltip));
    await moment(tester);
  }

  Future<void> swipe(WidgetTester tester, String name, double dx) async {
    await tester.drag(find.text(name), Offset(dx, 0));
    await moment(tester);
  }

  Future<void> refuse(WidgetTester tester, Completer<void> answer) async {
    answer.completeError(Exception('refused'));
    await tester.pumpAndSettle();
  }

  group('pin', () {
    testWidgets('shows at once, without a loading dialog', (tester) async {
      await pump(tester);
      final answer = holdRequests().single;
      await selectAndTap(tester, 'Harrison Young', 'Pin');
      expect(loader(), findsNothing);
      // The chat moves from the list to the pinned row.
      expect(pinnedAvatars(), findsOneWidget);
      expect(row('Harrison Young'), findsNothing);
      expect(rooms['!harrison:x']!.calls, ['favourite:true']);

      answer.complete();
      await tester.pumpAndSettle();
      expect(pinnedAvatars(), findsOneWidget);
      expect(find.byType(SnackBar), findsNothing);
      await finish(tester);
    });

    testWidgets('a refused pin goes back and says so', (tester) async {
      await pump(tester);
      final answer = holdRequests().single;
      await selectAndTap(tester, 'Harrison Young', 'Pin');
      await refuse(tester, answer);
      expect(pinnedAvatars(), findsNothing);
      expect(row('Harrison Young'), findsOneWidget);
      expect(find.text("Couldn't pin"), findsOneWidget);
      expect(
        tester.widget<SnackBar>(find.byType(SnackBar)).persist,
        isNot(isTrue),
      );
      await finish(tester);
    });
  });

  group('mute', () {
    testWidgets('shows at once, without a loading dialog', (tester) async {
      await pump(tester);
      final answer = holdRequests().single;
      await selectAndTap(tester, 'Harrison Young', 'Hide alerts');
      expect(loader(), findsNothing);
      expect(
        rowIcon('Harrison Young', Icons.notifications_off_outlined),
        findsOneWidget,
      );
      expect(rooms['!harrison:x']!.calls, ['push:mentionsOnly']);
      answer.complete();
      await tester.pumpAndSettle();
      expect(
        rowIcon('Harrison Young', Icons.notifications_off_outlined),
        findsOneWidget,
      );
      await finish(tester);
    });

    testWidgets('a refused mute goes back and says so', (tester) async {
      await pump(tester);
      final answer = holdRequests().single;
      await selectAndTap(tester, 'Harrison Young', 'Hide alerts');
      await refuse(tester, answer);
      expect(
        rowIcon('Harrison Young', Icons.notifications_off_outlined),
        findsNothing,
      );
      expect(find.text("Couldn't mute"), findsOneWidget);
      await finish(tester);
    });

    testWidgets('mute then unmute before the answer ends unmuted, sent in '
        'order', (tester) async {
      await pump(tester);
      final answers = holdRequests(2);
      await selectAndTap(tester, 'Harrison Young', 'Hide alerts');
      await selectAndTap(tester, 'Harrison Young', 'Show alerts');
      expect(loader(), findsNothing);
      expect(muted(), findsNothing);
      // The unmute waits for the mute's answer.
      expect(rooms['!harrison:x']!.calls, ['push:mentionsOnly']);

      answers[0].complete();
      await tester.pumpAndSettle();
      answers[1].complete();
      await tester.pumpAndSettle();
      expect(rooms['!harrison:x']!.calls, ['push:mentionsOnly', 'push:notify']);
      expect(muted(), findsNothing);
      await finish(tester);
    });

    testWidgets('a mute refused after an unmute was made leaves it unmuted', (
      tester,
    ) async {
      await pump(tester);
      final answers = holdRequests(2);
      await selectAndTap(tester, 'Harrison Young', 'Hide alerts');
      await selectAndTap(tester, 'Harrison Young', 'Show alerts');
      await refuse(tester, answers[0]);
      // The server never held the mute, so the unmute has nothing to send.
      expect(rooms['!harrison:x']!.calls, ['push:mentionsOnly']);
      expect(muted(), findsNothing);
      expect(find.byType(SnackBar), findsNothing);
      answers[1].complete();
      await finish(tester);
    });

    testWidgets('an unmute refused after the mute was taken goes back to '
        'muted', (tester) async {
      await pump(tester);
      final answers = holdRequests(2);
      await selectAndTap(tester, 'Harrison Young', 'Hide alerts');
      await selectAndTap(tester, 'Harrison Young', 'Show alerts');
      answers[0].complete();
      await tester.pumpAndSettle();
      await refuse(tester, answers[1]);
      expect(muted(), findsOneWidget);
      expect(find.text("Couldn't turn notifications back on"), findsOneWidget);
      await finish(tester);
    });

    testWidgets("the rail's Mute all chats shows at once and goes back on "
        'refusal', (tester) async {
      await pump(tester);
      final answers = holdRequests(2);
      await tester.tap(
        find.byTooltip('iMessage'),
        buttons: kSecondaryButton,
        kind: PointerDeviceKind.mouse,
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Mute all chats'));
      await moment(tester);
      expect(loader(), findsNothing);
      for (final name in ['Harrison Young', 'Sam Lee']) {
        expect(rowIcon(name, Icons.notifications_off_outlined), findsOneWidget);
      }
      answers[0].complete();
      await refuse(tester, answers[1]);
      expect(
        rowIcon('Harrison Young', Icons.notifications_off_outlined),
        findsOneWidget,
      );
      expect(
        rowIcon('Sam Lee', Icons.notifications_off_outlined),
        findsNothing,
      );
      expect(find.text("Couldn't mute"), findsOneWidget);
      await finish(tester);
    });
  });

  group('read and unread', () {
    testWidgets('mark unread shows at once, without a loading dialog', (
      tester,
    ) async {
      await pump(tester);
      final answer = holdRequests().single;
      await selectAndTap(tester, 'Harrison Young', 'Mark as unread');
      expect(loader(), findsNothing);
      expect(bold(tester, 'Harrison Young'), isTrue);
      expect(rooms['!harrison:x']!.calls, ['unread:true']);
      answer.complete();
      await tester.pumpAndSettle();
      expect(bold(tester, 'Harrison Young'), isTrue);
      await finish(tester);
    });

    testWidgets('a refused mark unread goes back and says so', (tester) async {
      await pump(tester);
      final answer = holdRequests().single;
      await selectAndTap(tester, 'Harrison Young', 'Mark as unread');
      await refuse(tester, answer);
      expect(bold(tester, 'Harrison Young'), isFalse);
      expect(find.text("Couldn't mark as unread"), findsOneWidget);
      await finish(tester);
    });

    testWidgets('a right swipe marks unread at once', (tester) async {
      await pump(tester);
      holdRequests();
      await swipe(tester, 'Harrison Young', 400);
      expect(loader(), findsNothing);
      expect(bold(tester, 'Harrison Young'), isTrue);
      await finish(tester);
    });

    testWidgets('mark read shows at once, without a loading dialog', (
      tester,
    ) async {
      await pump(tester);
      expect(bold(tester, 'Squad Goals'), isTrue);
      final answer = holdRequests().single;
      await selectAndTap(tester, 'Squad Goals', 'Mark as read');
      expect(loader(), findsNothing);
      expect(bold(tester, 'Squad Goals'), isFalse);
      expect(rooms['!squad:x']!.calls, ['read']);
      answer.complete();
      await tester.pumpAndSettle();
      expect(bold(tester, 'Squad Goals'), isFalse);
      await finish(tester);
    });

    testWidgets('a refused mark read goes back and says so', (tester) async {
      await pump(tester);
      final answer = holdRequests().single;
      await selectAndTap(tester, 'Squad Goals', 'Mark as read');
      await refuse(tester, answer);
      expect(bold(tester, 'Squad Goals'), isTrue);
      expect(rooms['!squad:x']!.notificationCount, 2);
      expect(find.text("Couldn't mark as read"), findsOneWidget);
      await finish(tester);
    });

    testWidgets('unread then read before the answer ends read', (tester) async {
      await pump(tester);
      final answers = holdRequests(2);
      await selectAndTap(tester, 'Harrison Young', 'Mark as unread');
      await selectAndTap(tester, 'Harrison Young', 'Mark as read');
      expect(bold(tester, 'Harrison Young'), isFalse);
      answers[0].complete();
      await tester.pumpAndSettle();
      answers[1].complete();
      await tester.pumpAndSettle();
      expect(rooms['!harrison:x']!.calls, ['unread:true', 'unread:false']);
      expect(bold(tester, 'Harrison Young'), isFalse);
      await finish(tester);
    });
  });

  group('archive', () {
    testWidgets('the row leaves at once, without a loading dialog', (
      tester,
    ) async {
      await pump(tester);
      final answer = holdRequests().single;
      await swipe(tester, 'Sam Lee', -400);
      expect(loader(), findsNothing);
      expect(row('Sam Lee'), findsNothing);
      expect(find.text('Sam Lee archived'), findsOneWidget);
      answer.complete();
      await tester.pumpAndSettle();
      expect(row('Sam Lee'), findsNothing);
      await finish(tester);
    });

    testWidgets('a refused archive brings the row back and says so', (
      tester,
    ) async {
      await pump(tester);
      final answer = holdRequests().single;
      await selectAndTap(tester, 'Sam Lee', 'Archive');
      expect(row('Sam Lee'), findsNothing);
      await refuse(tester, answer);
      expect(row('Sam Lee'), findsOneWidget);
      expect(find.text("Couldn't archive"), findsOneWidget);
      // The Undo of the archive goes with it.
      expect(find.text('Undo'), findsNothing);
      await finish(tester);
    });

    testWidgets('Undo brings the row back at once', (tester) async {
      await pump(tester);
      final answers = holdRequests(2);
      await swipe(tester, 'Sam Lee', -400);
      await tester.tap(find.text('Undo'));
      await moment(tester);
      expect(loader(), findsNothing);
      expect(row('Sam Lee'), findsOneWidget);
      answers[0].complete();
      await tester.pumpAndSettle();
      answers[1].complete();
      await tester.pumpAndSettle();
      expect(row('Sam Lee'), findsOneWidget);
      expect(find.byType(SnackBar), findsNothing);
      await finish(tester);
    });
  });

  group('low priority', () {
    setUp(() => AppSettings.chatListSwipeLeft.setItem('lowPriority'));

    testWidgets('a left swipe shows at once and Undo takes it back at once', (
      tester,
    ) async {
      await pump(tester);
      final answers = holdRequests(2);
      await swipe(tester, 'Sam Lee', -400);
      expect(loader(), findsNothing);
      expect(rowIcon('Sam Lee', Icons.low_priority), findsOneWidget);
      expect(find.text('Sam Lee moved to low priority'), findsOneWidget);

      await tester.tap(find.text('Undo'));
      await moment(tester);
      expect(loader(), findsNothing);
      expect(rowIcon('Sam Lee', Icons.low_priority), findsNothing);
      answers[0].complete();
      await tester.pumpAndSettle();
      answers[1].complete();
      await tester.pumpAndSettle();
      expect(rooms['!sam:x']!.calls, ['lowPriority:true', 'lowPriority:false']);
      expect(rowIcon('Sam Lee', Icons.low_priority), findsNothing);
      await finish(tester);
    });

    testWidgets('a refused low priority goes back and says so', (tester) async {
      await pump(tester);
      final answer = holdRequests().single;
      await swipe(tester, 'Sam Lee', -400);
      await refuse(tester, answer);
      expect(rowIcon('Sam Lee', Icons.low_priority), findsNothing);
      expect(find.text("Couldn't change low priority"), findsOneWidget);
      await finish(tester);
    });
  });

  group('status', () {
    const me = '@me:x';

    Future<void> setStatus(WidgetTester tester, String status) async {
      unawaited(
        tester
            .state<ChatListController>(find.byType(ChatList).first)
            .setStatus(),
      );
      await tester.pumpAndSettle();
      // The dialog's field, over the list's search field.
      await tester.enterText(find.byType(TextField).last, status);
      await tester.tap(find.text('Ok'));
      await moment(tester);
    }

    testWidgets('a new status shows at once, without a loading dialog', (
      tester,
    ) async {
      expect(client.userID, me);
      await pump(tester);
      final answer = holdRequests().single;
      await setStatus(tester, 'At lunch');
      expect(loader(), findsNothing);
      expect(client.presences[me]?.statusMsg, 'At lunch');
      expect(client.statusesSent, ['At lunch']);
      answer.complete();
      await tester.pumpAndSettle();
      expect(client.presences[me]?.statusMsg, 'At lunch');
      await finish(tester);
    });

    testWidgets('a refused status goes back and says so', (tester) async {
      client.presences[me] = CachedPresence(
        PresenceType.online,
        null,
        'Working',
        true,
        me,
      );
      await pump(tester);
      final answer = holdRequests().single;
      await setStatus(tester, 'At lunch');
      await refuse(tester, answer);
      expect(client.presences[me]?.statusMsg, 'Working');
      expect(find.text("Couldn't set your status"), findsOneWidget);
      await finish(tester);
    });
  });

  // The chat's pin button runs these and rebuilds (ChatController.pinEvent).
  group('pinned messages', () {
    testWidgets('show at once and stay once sent', (tester) async {
      final room = rooms['!harrison:x']!;
      final answer = holdRequests().single;
      final result = room.setPinnedEventsQuickly(['\$a']);
      expect(room.pinnedEventIds, ['\$a']);
      await tester.pump();
      expect(client.statesSent, [
        'm.room.pinned_events !harrison:x {"pinned":["\$a"]}',
      ]);
      answer.complete();
      expect(await result, OptimisticResult.sent);
      expect(room.pinnedEventIds, ['\$a']);
    });

    testWidgets('refused, go back to those pinned before', (tester) async {
      final room = rooms['!harrison:x']!;
      room.setState(
        StrippedStateEvent(
          type: EventTypes.RoomPinnedEvents,
          content: {
            'pinned': ['\$old'],
          },
          senderId: '@me:x',
          stateKey: '',
        ),
      );
      final answer = holdRequests().single;
      final result = room.setPinnedEventsQuickly(['\$old', '\$a']);
      expect(room.pinnedEventIds, ['\$old', '\$a']);
      answer.completeError(Exception('refused'));
      expect(await result, OptimisticResult.failed);
      expect(room.pinnedEventIds, ['\$old']);
    });
  });
}
