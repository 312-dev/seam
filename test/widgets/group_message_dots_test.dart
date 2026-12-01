// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

// ignore_for_file: depend_on_referenced_packages

import 'dart:ui' show PointerDeviceKind;

import 'package:fluffychat/pages/chat/chat.dart';
import 'package:fluffychat/pages/chat/events/message.dart';
import 'package:fluffychat/pages/chat/events/reactors_sheet.dart';
import 'package:fluffychat/pages/chat/events/reply_content.dart';
import 'package:fluffychat/pages/chat/events/sender_online_status.dart';
import 'package:fluffychat/pages/chat/read_status_mark.dart';
import 'package:fluffychat/pages/chat/typing_indicators.dart';
import 'package:fluffychat/pages/chat_list/chat_list_item.dart';
import 'package:fluffychat/utils/merged_contacts/store.dart';
import 'package:fluffychat/utils/online_status.dart';
import 'package:fluffychat/widgets/avatar.dart';
import 'package:fluffychat/widgets/presence_dot.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter_test/flutter_test.dart' hide group;
import 'package:flutter_test/flutter_test.dart' as t show group;
import 'package:material_ui/material_ui.dart';
import 'package:matrix/matrix.dart';

import '../pages/chat_list/chat_list_fakes.dart';
import 'online_status_harness.dart';

/// The online dot on the sender's avatar beside a group's messages.
void main() {
  const online = PresenceType.online;
  const away = PresenceType.unavailable;
  const offline = PresenceType.offline;

  late OnlineStatusFixture fix;
  late FakeChatListRoom group;

  String ghost(String number) => OnlineStatusFixture.iMessageOf(number);

  Event message(
    Room room,
    String sender,
    String body,
    int minute, {
    Map<String, Object?> extra = const {},
    String type = EventTypes.Message,
  }) => Event(
    content: {'msgtype': 'm.text', 'body': body, ...extra},
    type: type,
    eventId: '\$$body',
    senderId: sender,
    originServerTs: DateTime(2026, 1, 1, 12, minute),
    room: room,
  );

  /// Sam and Alex are linked to Xbox, Jo is on iMessage alone.
  void fill({String? samChoice}) {
    fix.linkAll({
      'c_sam': fix.person('0187', 'Sam', choice: samChoice),
      'c_alex': fix.person('0142', 'Alex'),
    });
    for (final (number, name) in [
      ('0187', 'Sam'),
      ('0142', 'Alex'),
      ('0199', 'Jo'),
    ]) {
      fix.addMember(group, ghost(number), name);
    }
    group.summary.mJoinedMemberCount = 5;
    group.timelineEvents = [
      message(group, ghost('0187'), 'from Sam', 0),
      message(group, ghost('0142'), 'from Alex 1', 1),
      message(group, ghost('0142'), 'from Alex', 2),
      message(group, ghost('0199'), 'from Jo', 3),
      message(group, '@me:x', 'from me', 4),
    ];
  }

  void sam(PresenceType type, {String? game}) =>
      fix.setPresence(type, user: '@xbox_0187:x', status: game);
  void alex(PresenceType type) => fix.setPresence(type, user: '@xbox_0142:x');

  setUp(() async {
    fix = await OnlineStatusFixture.create();
    group = fix.addGroup('!grp:x');
  });

  tearDown(() async {
    await OnlineStatus.setEnabled(true);
    tearDownFakeChatList(fix.client);
  });

  Future<void> open(WidgetTester tester, {String? contactId}) =>
      fix.show(tester, ChatPage(roomId: group.id, contactId: contactId));

  Finder rowOf(String body) => find.ancestor(
    of: find.textContaining(body, findRichText: true),
    matching: find.byType(Message),
  );

  /// The dot beside the message [body]; null without one, or an avatar.
  Color? dot(WidgetTester tester, String body) {
    final dots = find.descendant(
      of: rowOf(body),
      matching: find.byType(PresenceDot),
    );
    expect(rowOf(body), findsWidgets);
    return dots.evaluate().isEmpty
        ? null
        : tester.widget<PresenceDot>(dots.first).color;
  }

  Finder avatarOf(String body) => find.descendant(
    of: find.descendant(
      of: rowOf(body),
      matching: find.byType(SenderOnlineStatus),
    ),
    matching: find.byType(Avatar),
  );

  String? tooltip(WidgetTester tester, String body) {
    final found = find.descendant(
      of: rowOf(body),
      matching: find.byType(Tooltip),
    );
    final messages = tester
        .widgetList<Tooltip>(found)
        .map((tooltip) => tooltip.message)
        .where((message) => message != null && message.isNotEmpty);
    return messages.isEmpty ? null : messages.single;
  }

  t.group('a dot', () {
    testWidgets('is green for online, orange for away, none else', (
      tester,
    ) async {
      fill();
      sam(online);
      alex(away);
      for (final number in ['0187', '0142', '0199']) {
        fix.setPresence(online, user: ghost(number));
      }
      await open(tester);
      expect(dot(tester, 'from Sam'), Colors.green);
      expect(dot(tester, 'from Alex'), Colors.orange);
      expect(dot(tester, 'from Jo'), isNull);
      expect(dot(tester, 'from me'), isNull);
      // Once a run, beside its last message.
      expect(avatarOf('from Alex'), findsOneWidget);
      expect(find.byType(SenderOnlineStatus), findsNWidgets(3));

      sam(away);
      alex(offline);
      await fix.settle(tester);
      expect(dot(tester, 'from Sam'), Colors.orange);
      expect(dot(tester, 'from Alex'), isNull);
    });

    testWidgets('is not shown for an unknown presence', (tester) async {
      fill();
      await open(tester);
      for (final body in ['from Sam', 'from Alex', 'from Jo']) {
        expect(dot(tester, body), isNull);
      }
    });

    testWidgets('keeps to hidden and chosen providers', (tester) async {
      fill(samChoice: 'hidden');
      sam(online);
      await open(tester);
      expect(dot(tester, 'from Sam'), isNull);
      final store = MergedContactsStore.forClient(fix.client);
      Future<void> choose(String? choice) async {
        await tester.runAsync(() => store.setOnlineStatus('c_sam', choice));
        await fix.settle(tester);
      }

      await choose('!xb0187:x');
      expect(dot(tester, 'from Sam'), Colors.green);
      await choose('!im0187:x');
      expect(dot(tester, 'from Sam'), isNull);
      await choose(null);
      expect(dot(tester, 'from Sam'), Colors.green);
      await tester.pump(const Duration(seconds: 4));
    });

    testWidgets('follows the switch at once', (tester) async {
      fill();
      sam(online);
      await open(tester);
      for (final on in [false, true]) {
        await OnlineStatus.setEnabled(on);
        await fix.settle(tester);
        expect(dot(tester, 'from Sam'), on ? Colors.green : null);
        expect(tooltip(tester, 'from Sam'), on ? 'Online on Xbox' : null);
        expect(fix.client.onPresenceChanged.listeners, on ? 1 : 0);
      }
    });

    testWidgets('is not shown in a group over the limit', (tester) async {
      fill();
      group.summary.mJoinedMemberCount = 51;
      sam(online);
      await open(tester);
      expect(dot(tester, 'from Sam'), isNull);
      expect(fix.client.fetched, isEmpty);
      expect(fix.client.onPresenceChanged.listeners, 0);
    });

    testWidgets('covers every room of linked groups, each by its network', (
      tester,
    ) async {
      fill();
      final other = fix.addGroup('!xgrp:x', network: 'Xbox');
      fix.addMember(other, '@xbox_0187:x', 'SamPlays');
      fix.addMember(other, '@xbox_7:x', 'Kai');
      other.summary.mJoinedMemberCount = 4;
      other.timelineEvents = [
        message(other, '@xbox_0187:x', 'on Xbox Sam', 5),
        message(other, '@xbox_7:x', 'on Xbox Kai', 6),
      ];
      fix.linkAll({
        'c_sam': {
          'rooms': ['!im0187:x', '!xb0187:x'],
          'updated': 1,
        },
        'c_grp': {
          'rooms': ['!grp:x', '!xgrp:x'],
          'send_via': '!grp:x',
          'updated': 1,
        },
      });
      sam(online, game: 'Halo');
      fix.setPresence(away, user: '@xbox_7:x');
      await open(tester, contactId: 'c_grp');
      expect(dot(tester, 'from Sam'), Colors.green);
      expect(tooltip(tester, 'from Sam'), 'Playing Halo on Xbox');
      expect(dot(tester, 'on Xbox Sam'), Colors.green);
      expect(tooltip(tester, 'on Xbox Sam'), 'Playing Halo');
      expect(dot(tester, 'on Xbox Kai'), Colors.orange);
      expect(find.text('1 online'), findsOneWidget);
    });

    testWidgets('covers a group linked while the chat is open', (tester) async {
      fill();
      for (final (id, network, kai) in [
        ('!xgrp:x', 'Xbox', '@xbox_7:x'),
        ('!xgrp2:x', 'Xbox', '@xbox_8:x'),
      ]) {
        final other = fix.addGroup(id, network: network);
        fix.addMember(other, kai, 'Kai');
        other.summary.mJoinedMemberCount = 3;
        fix.setPresence(online, user: kai);
      }
      fix.linkAll({
        'c_grp': {
          'rooms': ['!grp:x', '!xgrp:x'],
          'send_via': '!grp:x',
          'updated': 1,
        },
      });
      await open(tester, contactId: 'c_grp');
      expect(find.text('1 online'), findsOneWidget);
      final store = MergedContactsStore.forClient(fix.client);
      await tester.runAsync(
        () => store.merge(['!xgrp2:x'], intoContactId: 'c_grp'),
      );
      await fix.settle(tester);
      expect(find.text('2 online'), findsOneWidget);
      await tester.pump(const Duration(seconds: 4));
    });

    testWidgets('follows the status to another network', (tester) async {
      OnlineStatus.supportedNetworks = {'xbox', 'telegram'};
      addTearDown(
        () => OnlineStatus.supportedNetworks = OnlineStatus.defaultNetworks,
      );
      fill();
      fix.addChat('!tg0187:x', 'Sam', '@telegram_1:x', 'Telegram');
      fix.linkAll({
        'c_sam': {
          'rooms': ['!im0187:x', '!tg0187:x', '!xb0187:x'],
          'updated': 1,
        },
      });
      sam(online);
      await open(tester);
      expect(tooltip(tester, 'from Sam'), 'Online on Xbox');
      fix.setPresence(online, user: '@telegram_1:x');
      await fix.settle(tester);
      expect(tooltip(tester, 'from Sam'), 'Online on Telegram');
    });

    testWidgets('takes the tap of the avatar, as does its ring', (
      tester,
    ) async {
      fill();
      sam(online);
      await open(tester);
      final avatar = tester.getRect(avatarOf('from Sam'));
      expect(avatar.size, const Size.square(Message.senderAvatarSize));
      // The dot is centered 5 in from the corner, 4 in radius, in a ring 6
      // in radius.
      for (final inset in [const Offset(5, 5), const Offset(5, 10.2)]) {
        await tester.tapAt(avatar.bottomRight - inset);
        await fix.settle(tester);
        expect(
          find.byWidgetPredicate((widget) => widget is PopupMenuItem),
          findsWidgets,
          reason: '$inset',
        );
        await tester.tapAt(const Offset(405, 790));
        await fix.settle(tester);
        expect(
          find.byWidgetPredicate((widget) => widget is PopupMenuItem),
          findsNothing,
        );
      }
    });

    testWidgets('adds no screen reader stop', (tester) async {
      final semantics = tester.ensureSemantics();
      fill();
      await open(tester);
      List<String> stops() {
        final labels = <String>[];
        void visit(SemanticsNode node) {
          labels.add('${node.label}|${node.tooltip}');
          node.visitChildren((child) {
            visit(child);
            return true;
          });
        }

        visit(
          tester
              .binding
              .renderViews
              .first
              .owner!
              .semanticsOwner!
              .rootSemanticsNode!,
        );
        return labels;
      }

      final before = stops();
      sam(away);
      await fix.settle(tester);
      expect(dot(tester, 'from Sam'), Colors.orange);
      expect(stops(), before);
      semantics.dispose();
    });
  });

  t.group('nothing on', () {
    testWidgets('a one-to-one chat', (tester) async {
      fix.link(sendVia: '!xbox:x');
      fix.setPresence(online);
      await fix.show(
        tester,
        const ChatPage(roomId: '!xbox:x', contactId: 'c_1'),
      );
      expect(find.byType(Message), findsWidgets);
      expect(find.byType(SenderOnlineStatus), findsNothing);
    });

    testWidgets('typing, read marks and replies', (tester) async {
      fill();
      sam(online);
      group.timelineEvents!.add(
        message(
          group,
          '@me:x',
          'my answer',
          5,
          extra: {
            'm.relates_to': {
              'm.in_reply_to': {'event_id': '\$from Sam'},
            },
          },
        ),
      );
      group.ephemerals['m.typing'] = BasicEvent(
        type: 'm.typing',
        content: {
          'user_ids': [ghost('0187')],
        },
      );
      await open(tester);
      for (final type in [TypingIndicators, ReplyContent, ReadStatusMark]) {
        expect(find.byType(type), findsWidgets, reason: '$type');
        expect(
          find.descendant(
            of: find.byType(type),
            matching: find.byType(PresenceDot),
          ),
          findsNothing,
          reason: '$type',
        );
      }
      // All there is: the header's avatar and one a run of the others'.
      expect(
        find.byType(PresenceDot),
        findsNWidgets(1 + find.byType(SenderOnlineStatus).evaluate().length),
      );
    });

    testWidgets('the list of who reacted', (tester) async {
      fill();
      sam(online);
      final target = group.timelineEvents!.first;
      final timeline = await group.getTimeline();
      timeline.aggregatedEvents[target.eventId] = {
        RelationshipTypes.reaction: {
          message(
            group,
            ghost('0187'),
            'reaction',
            6,
            type: EventTypes.Reaction,
            extra: {
              'm.relates_to': {
                'rel_type': RelationshipTypes.reaction,
                'event_id': target.eventId,
                'key': 'x',
              },
            },
          ),
        },
      };
      await fix.show(
        tester,
        Scaffold(
          body: ReactorsSheet(
            event: target,
            timeline: timeline,
            initialKey: 'x',
          ),
        ),
      );
      expect(find.text('Sam'), findsOneWidget);
      expect(find.byType(PresenceDot), findsNothing);
    });

    testWidgets('the chat list', (tester) async {
      fill();
      sam(online);
      await fix.show(
        tester,
        Scaffold(
          body: ListView(children: [ChatListItem(group, onTap: () {})]),
        ),
      );
      expect(find.byType(ChatListItem), findsOneWidget);
      expect(find.byType(PresenceDot), findsNothing);
      expect(fix.client.fetched, isEmpty);
    });
  });

  t.group('cost', () {
    /// The widgets rebuilt while [action] runs, by type; a sender's status
    /// by the sender.
    Future<List<String>> rebuilt(
      WidgetTester tester,
      Future<void> Function() action,
    ) async {
      final built = <String>[];
      debugOnRebuildDirtyWidget = (element, builtOnce) {
        final widget = element.widget;
        built.add(
          widget is SenderOnlineStatus
              ? 'sender ${widget.userId}'
              : '${widget.runtimeType}',
        );
      };
      await action();
      debugOnRebuildDirtyWidget = null;
      return built;
    }

    /// Shows what a presence update brought, without the pauses in which
    /// other things of the chat rebuild.
    Future<void> deliver(WidgetTester tester) async {
      await tester.idle();
      await tester.pump();
      await tester.idle();
      await tester.pump();
    }

    testWidgets('a change rebuilds that sender alone', (tester) async {
      fill();
      sam(online);
      alex(online);
      await open(tester);
      final built = await rebuilt(tester, () async {
        sam(away);
        await deliver(tester);
      });
      expect(built.where((name) => name.startsWith('sender')).toSet(), {
        'sender ${ghost('0187')}',
      });
      expect(built, isNot(contains('Message')));
      expect(built, isNot(contains('ChatView')));
      expect(built, isNot(contains('ChatEventList')));
      expect(dot(tester, 'from Sam'), Colors.orange);
    });

    testWidgets('a game rebuilds its sender and not the count', (tester) async {
      fill();
      sam(online);
      await open(tester);
      final built = await rebuilt(tester, () async {
        sam(online, game: 'Halo');
        await deliver(tester);
      });
      expect(built, contains('sender ${ghost('0187')}'));
      expect(built, isNot(contains('GroupMembersLine')));
      expect(tooltip(tester, 'from Sam'), 'Playing Halo on Xbox');
    });

    testWidgets('an unchanged presence rebuilds nothing', (tester) async {
      fill();
      sam(online, game: 'Halo');
      alex(away);
      await open(tester);
      final quiet = await rebuilt(tester, () => deliver(tester));
      final built = await rebuilt(tester, () async {
        // As the bridge sends them every 20 seconds.
        fix.client.onPresenceChanged
          ..add(CachedPresence(online, 20000, 'Halo', null, '@xbox_0187:x'))
          ..add(CachedPresence(away, 20000, null, null, '@xbox_0142:x'));
        await deliver(tester);
      });
      expect(built, quiet);
      expect(built, isEmpty);
    });

    testWidgets('one fetch a person and one subscription a chat, however '
        'much is scrolled', (tester) async {
      fill();
      sam(online);
      alex(away);
      group.timelineEvents = [
        for (var i = 0; i < 120; i++)
          message(
            group,
            ghost(['0187', '0142', '0199'][i % 3]),
            'message $i',
            i ~/ 3,
          ),
      ];
      await open(tester);
      expect(fix.client.fetched..sort(), ['@xbox_0142:x', '@xbox_0187:x']);
      expect(fix.client.onPresenceChanged.listeners, 1);
      expect(fix.client.onPresenceChanged.everListened, 1);
      expect(dot(tester, 'message 117'), Colors.green);
      for (var i = 0; i < 6; i++) {
        await tester.dragFrom(const Offset(380, 300), const Offset(0, 400));
        await fix.settle(tester);
      }
      expect(find.textContaining('message 117'), findsNothing);
      expect(find.byType(SenderOnlineStatus), findsWidgets);
      expect(fix.client.fetched, hasLength(2));
      expect(fix.client.onPresenceChanged.listeners, 1);
      expect(fix.client.onPresenceChanged.everListened, 1);
    });
  });

  t.group('the tooltip', () {
    Future<TestGesture> newMouse(WidgetTester tester) async {
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: Offset.zero);
      addTearDown(mouse.removePointer);
      return mouse;
    }

    Future<void> hover(
      WidgetTester tester,
      String body, [
      TestGesture? moved,
    ]) async {
      final mouse = moved ?? await newMouse(tester);
      await mouse.moveTo(tester.getCenter(avatarOf(body)));
      await fix.settle(tester);
    }

    testWidgets('says the status under a mouse', (tester) async {
      fill();
      sam(online, game: 'Halo Infinite');
      await open(tester);
      expect(find.text('Playing Halo Infinite on Xbox'), findsNothing);
      await hover(tester, 'from Sam');
      expect(find.text('Playing Halo Infinite on Xbox'), findsOneWidget);
    });

    testWidgets('is absent without a status', (tester) async {
      fill(samChoice: 'hidden');
      sam(online);
      alex(offline);
      fix.setPresence(online, user: ghost('0199'));
      await open(tester);
      final mouse = await newMouse(tester);
      for (final body in ['from Sam', 'from Alex', 'from Jo']) {
        expect(tooltip(tester, body), isNull, reason: body);
        await hover(tester, body, mouse);
        for (final text in ['Online', 'Offline', 'Away']) {
          expect(find.textContaining(text), findsNothing, reason: body);
        }
        await mouse.moveTo(Offset.zero);
        await fix.settle(tester);
      }
    });

    testWidgets('is not for a touch', (tester) async {
      fill();
      sam(online);
      await open(tester);
      final touch = await tester.startGesture(
        tester.getCenter(avatarOf('from Sam')),
      );
      await tester.pump(const Duration(seconds: 2));
      expect(find.text('Online on Xbox'), findsNothing);
      await touch.up();
      await fix.settle(tester);
    });

    testWidgets('coming and going keeps the avatar', (tester) async {
      fill();
      await open(tester);
      final avatar = tester.element(avatarOf('from Sam'));
      sam(online);
      await fix.settle(tester);
      expect(tester.element(avatarOf('from Sam')), same(avatar));
      sam(offline);
      await fix.settle(tester);
      expect(tester.element(avatarOf('from Sam')), same(avatar));
    });
  });
}
