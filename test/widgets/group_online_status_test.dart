// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

// ignore_for_file: depend_on_referenced_packages

import 'package:fluffychat/pages/chat/chat.dart';
import 'package:fluffychat/pages/chat/chat_app_bar_title.dart';
import 'package:fluffychat/pages/chat_details/chat_details.dart';
import 'package:fluffychat/pages/chat_details/participant_list_item.dart';
import 'package:fluffychat/pages/chat_list/chat_list_item.dart';
import 'package:fluffychat/pages/chat_members/chat_members.dart';
import 'package:fluffychat/utils/matrix_features.dart';
import 'package:fluffychat/utils/media_browser/fake_media_browser_source.dart';
import 'package:fluffychat/utils/merged_contacts/merged_contact.dart';
import 'package:fluffychat/utils/merged_contacts/model.dart';
import 'package:fluffychat/utils/merged_contacts/store.dart';
import 'package:fluffychat/utils/room_kind.dart';
import 'package:fluffychat/widgets/avatar.dart';
import 'package:fluffychat/widgets/presence_builder.dart';
import 'package:fluffychat/widgets/presence_dot.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart' hide group;
import 'package:flutter_test/flutter_test.dart' as t show group;
import 'package:material_ui/material_ui.dart';
import 'package:matrix/matrix.dart';

import '../pages/chat_list/chat_list_fakes.dart';
import 'online_status_harness.dart';

/// Who in a group is online: the count in its header, the dot and line of
/// each member, and the choice in a member's menu.
void main() {
  const online = PresenceType.online;
  const away = PresenceType.unavailable;

  late OnlineStatusFixture fix;
  late FakeChatListRoom group;

  String ghost(String number) => OnlineStatusFixture.iMessageOf(number);

  /// Sam and Alex are linked to Xbox, Jo is on iMessage alone.
  void fill({String? sam, String? alex}) {
    fix.linkAll({
      'c_sam': fix.person('0187', 'Sam', choice: sam),
      'c_alex': fix.person('0142', 'Alex', choice: alex),
    });
    fix.addMember(group, ghost('0187'), 'Sam');
    fix.addMember(group, ghost('0142'), 'Alex');
    fix.addMember(group, ghost('0199'), 'Jo');
    group.summary.mJoinedMemberCount = 5;
  }

  void sam(PresenceType type, {String? game}) =>
      fix.setPresence(type, user: '@xbox_0187:x', status: game);
  void alex(PresenceType type) => fix.setPresence(type, user: '@xbox_0142:x');

  setUp(() async {
    fix = await OnlineStatusFixture.create();
    group = fix.addGroup('!grp:x');
    ChatDetailsController.debugMediaSource = (_) => FakeMediaBrowserSource({});
  });

  tearDown(() {
    ChatDetailsController.debugMediaSource = null;
    tearDownFakeChatList(fix.client);
  });

  Future<void> openChat(WidgetTester tester) =>
      fix.show(tester, ChatPage(roomId: group.id));

  /// The line under the group's title, as read.
  String? line(WidgetTester tester) {
    final texts = find.descendant(
      of: find.byWidgetPredicate(
        (widget) => widget is GroupMembersLine || widget is OnlineStatusLine,
      ),
      matching: find.byType(RichText),
    );
    return texts.evaluate().isEmpty
        ? null
        : tester.widget<RichText>(texts).text.toPlainText();
  }

  t.group('header', () {
    testWidgets('counts who is online, live', (tester) async {
      fill();
      await openChat(tester);
      expect(line(tester), 'You, Alex, Jo, Sam');
      sam(online);
      await fix.settle(tester);
      expect(line(tester), '1 online · You, Alex, Jo, Sam');
      alex(online);
      await fix.settle(tester);
      expect(line(tester), '2 online · You, Alex, Jo, Sam');
      sam(away);
      await fix.settle(tester);
      expect(line(tester), '1 online · You, Alex, Jo, Sam');
      alex(PresenceType.offline);
      await fix.settle(tester);
      expect(line(tester), 'You, Alex, Jo, Sam');
    });

    testWidgets('the count is medium on surface, and the names are cut', (
      tester,
    ) async {
      fill();
      sam(online);
      await openChat(tester);
      final text = tester.widget<RichText>(
        find.descendant(
          of: find.byType(GroupMembersLine),
          matching: find.byType(RichText),
        ),
      );
      expect(text.maxLines, 1);
      expect(text.overflow, TextOverflow.ellipsis);
      TextStyle? count;
      text.text.visitChildren((span) {
        if (span is TextSpan && span.text == '1 online') count = span.style;
        return true;
      });
      final scheme = Theme.of(
        tester.element(find.byType(GroupMembersLine)),
      ).colorScheme;
      expect(count?.fontWeight, FontWeight.w500);
      expect(count?.color, scheme.onSurface);
    });

    testWidgets('a person on two networks in it counts once', (tester) async {
      fill();
      fix.addMember(group, '@xbox_0187:x', 'SamPlays');
      sam(online);
      await openChat(tester);
      expect(line(tester), startsWith('1 online'));
    });

    testWidgets('hidden and chosen providers are kept to', (tester) async {
      fill(sam: 'hidden', alex: '!im0142:x');
      sam(online);
      alex(online);
      await openChat(tester);
      expect(line(tester), 'You, Alex, Jo, Sam');
      final store = MergedContactsStore.forClient(fix.client);
      await tester.runAsync(() => store.setOnlineStatus('c_sam', null));
      await fix.settle(tester);
      expect(line(tester), startsWith('1 online'));
      await tester.runAsync(() => store.setOnlineStatus('c_alex', '!xb0142:x'));
      await fix.settle(tester);
      expect(line(tester), startsWith('2 online'));
      await tester.pump(const Duration(seconds: 4));
    });

    testWidgets('a member without a chat counts by their own ghost, where '
        'the network has online status', (tester) async {
      group = fix.addGroup('!xgrp:x', network: 'Xbox');
      fix.addMember(group, '@xbox_7:x', 'Kai');
      fix.addMember(group, '@xboxbot:x', 'Xbox bridge bot');
      fix.addMember(group, '@xbox_svc:x', 'Service');
      group.setState(
        StrippedStateEvent(
          type: RoomKind.functionalMembersType,
          content: {
            'service_members': ['@xbox_svc:x'],
          },
          senderId: '@xboxbot:x',
          stateKey: '',
        ),
      );
      group.summary.mJoinedMemberCount = 4;
      for (final user in ['@xbox_7:x', '@xboxbot:x', '@xbox_svc:x', '@me:x']) {
        fix.setPresence(online, user: user);
      }
      await openChat(tester);
      expect(line(tester), startsWith('1 online'));
      expect(fix.client.fetched.toSet(), {'@xbox_7:x'});
    });

    testWidgets('the user does not count, linked or not', (tester) async {
      fill();
      fix.addChat('!self:x', 'Gray', '@me:x', 'iMessage');
      fix.addChat('!selfxb:x', 'Gray', '@xbox_9:x', 'Xbox');
      fix.linkAll({
        'c_me': {
          'rooms': ['!self:x', '!selfxb:x'],
          'updated': 1,
        },
      });
      fix.setPresence(online, user: '@xbox_9:x');
      await openChat(tester);
      expect(line(tester), 'You, Alex, Jo, Sam');
    });

    testWidgets('someone who left does not count', (tester) async {
      fill();
      fix.addMember(group, ghost('0187'), 'Sam', membership: 'leave');
      sam(online);
      await openChat(tester);
      expect(line(tester), 'You, Alex, Jo');
    });

    testWidgets('an iMessage ghost said to be online does not count', (
      tester,
    ) async {
      fill();
      for (final number in ['0187', '0142', '0199']) {
        fix.setPresence(online, user: ghost(number));
      }
      await openChat(tester);
      expect(line(tester), 'You, Alex, Jo, Sam');
      expect(fix.client.fetched.toSet(), {'@xbox_0187:x', '@xbox_0142:x'});
    });

    testWidgets('a group like one the m.direct lists is nobody\'s chat', (
      tester,
    ) async {
      fill();
      // The bridge says Sam's listed chat is a group.
      fix.client
          .getRoomById('!im0187:x')!
          .setState(
            StrippedStateEvent(
              type: 'm.bridge',
              content: {
                'bridgebot': '@imessagebot:x',
                'com.beeper.room_type': 'group',
              },
              senderId: '@imessagebot:x',
              stateKey: 'net/!im0187:x',
            ),
          );
      sam(online);
      await openChat(tester);
      expect(line(tester), 'You, Alex, Jo, Sam');
    });

    testWidgets('a chat only its bridge calls one-to-one is found', (
      tester,
    ) async {
      fill();
      final room = fix.client.getRoomById('!im0187:x')!;
      room.setState(
        StrippedStateEvent(
          type: 'm.bridge',
          content: {
            'bridgebot': '@imessagebot:x',
            'com.beeper.room_type': 'dm',
          },
          senderId: '@imessagebot:x',
          stateKey: 'net/!im0187:x',
        ),
      );
      final direct = {...fix.client.accountData['m.direct']!.content}
        ..remove(ghost('0187'));
      fix.client.accountData['m.direct'] = BasicEvent(
        type: 'm.direct',
        content: direct,
      );
      sam(online);
      await openChat(tester);
      expect(line(tester), startsWith('1 online'));
    });

    testWidgets('a group over the limit follows nobody', (tester) async {
      fill();
      group.summary.mJoinedMemberCount = 51;
      sam(online);
      await openChat(tester);
      expect(line(tester), 'You, Alex, Jo, Sam');
      expect(fix.client.fetched, isEmpty);
      expect(fix.client.onPresenceChanged.listeners, 0);
    });

    testWidgets('a group without a source follows nobody', (tester) async {
      fix.addMember(group, ghost('0199'), 'Jo');
      group.summary.mJoinedMemberCount = 3;
      await openChat(tester);
      expect(line(tester), 'You, Jo');
      expect(fix.client.fetched, isEmpty);
      expect(fix.client.onPresenceChanged.listeners, 0);
    });

    testWidgets('linked groups show the count alone, each person once', (
      tester,
    ) async {
      fill();
      final other = fix.addGroup('!xgrp:x', network: 'Xbox');
      fix.addMember(other, '@xbox_0187:x', 'SamPlays');
      fix.addMember(other, '@xbox_7:x', 'Kai');
      other.summary.mJoinedMemberCount = 4;
      fix.linkAll({
        ...(fix
                    .client
                    .accountData[MergedContactsData.accountDataType]!
                    .content['contacts']
                as Map)
            .cast(),
        'c_grp': {
          'rooms': ['!grp:x', '!xgrp:x'],
          'send_via': '!grp:x',
          'updated': 1,
        },
      });
      await fix.show(
        tester,
        const ChatPage(roomId: '!grp:x', contactId: 'c_grp'),
      );
      expect(find.byType(GroupMembersLine), findsNothing);
      expect(line(tester), isNull);
      sam(online);
      await fix.settle(tester);
      expect(line(tester), '1 online');
      fix.setPresence(online, user: '@xbox_7:x');
      alex(online);
      await fix.settle(tester);
      expect(line(tester), '3 online');
      alex(away);
      sam(PresenceType.offline);
      fix.setPresence(away, user: '@xbox_7:x');
      await fix.settle(tester);
      expect(line(tester), isNull);
    });
  });

  t.group('members', () {
    final rows = find.byType(ParticipantListItem);

    Finder row(String name) =>
        find.ancestor(of: find.text(name), matching: rows);

    String? subtitle(WidgetTester tester, String name) =>
        ((tester
                    .widget<ListTile>(
                      find.descendant(
                        of: row(name),
                        matching: find.byType(ListTile),
                      ),
                    )
                    .subtitle)
                as Text?)
            ?.data;

    Color? dot(WidgetTester tester, String name) => tester
        .widget<PresenceDot>(
          find.descendant(of: row(name), matching: find.byType(PresenceDot)),
        )
        .color;

    Future<void> openDetails(WidgetTester tester) async {
      await fix.show(tester, ChatDetails(roomId: group.id));
      tester.view.physicalSize = const Size(411 * 2, 2000 * 2);
      await fix.settle(tester);
    }

    testWidgets('the details show each status and the count', (tester) async {
      fill();
      await openDetails(tester);
      expect(find.text('3 other people'), findsOneWidget);
      expect(subtitle(tester, 'Sam'), '+1 312 555 0187');
      expect(dot(tester, 'Sam'), isNull);

      sam(online, game: 'Halo Infinite');
      alex(online);
      await fix.settle(tester);
      expect(find.text('3 other people · 2 online'), findsOneWidget);
      expect(subtitle(tester, 'Sam'), 'Playing Halo Infinite on Xbox');
      expect(dot(tester, 'Sam'), Colors.green);
      expect(subtitle(tester, 'Alex'), 'Online on Xbox');
      expect(subtitle(tester, 'Jo'), '+1 312 555 0199');
      expect(dot(tester, 'Jo'), isNull);
      expect(dot(tester, 'You'), isNull);
      final avatar = find.descendant(
        of: row('Sam'),
        matching: find.byType(Avatar),
      );
      expect(tester.getSize(avatar.first).width, 48);
      // Sorting does not follow the status.
      final tops = [
        for (final name in ['Alex', 'Jo', 'Sam', 'You'])
          tester.getTopLeft(row(name)).dy,
      ];
      expect(tops, orderedEquals([...tops]..sort()));

      alex(away);
      await fix.settle(tester);
      expect(find.text('3 other people · 1 online'), findsOneWidget);
      expect(subtitle(tester, 'Alex'), 'Away on Xbox');
      expect(dot(tester, 'Alex'), Colors.orange);
      sam(PresenceType.offline);
      await fix.settle(tester);
      expect(find.text('3 other people'), findsOneWidget);
      expect(subtitle(tester, 'Sam'), '+1 312 555 0187');
      expect(dot(tester, 'Sam'), isNull);
    });

    testWidgets('on the group\'s own network the status is not named', (
      tester,
    ) async {
      group = fix.addGroup('!xgrp:x', network: 'Xbox');
      fix.addMember(group, '@xbox_7:x', 'Kai');
      group.summary.mJoinedMemberCount = 3;
      fix.setPresence(online, user: '@xbox_7:x');
      await openDetails(tester);
      expect(subtitle(tester, 'Kai'), 'Online');
    });

    testWidgets('a ghost never takes the Matrix presence dot', (tester) async {
      await MatrixFeatures.forClient(
        fix.client,
      ).setOverride(MatrixFeature.status, MatrixFeatureOverride.show);
      fill();
      fix.setPresence(online, user: ghost('0199'));
      await openDetails(tester);
      expect(
        find.descendant(of: row('Jo'), matching: find.byType(PresenceBuilder)),
        findsNothing,
      );
      expect(dot(tester, 'Jo'), isNull);
    });

    testWidgets('the members page shows the same', (tester) async {
      fill();
      fix.client.serverMembers[group.id] = [
        for (final (i, (id, name)) in [
          ('@me:x', 'Gray'),
          (ghost('0187'), 'Sam'),
          (ghost('0142'), 'Alex'),
          (ghost('0199'), 'Jo'),
        ].indexed)
          MatrixEvent(
            type: EventTypes.RoomMember,
            content: {'membership': 'join', 'displayname': name},
            senderId: id,
            stateKey: id,
            eventId: '\$m$i',
            originServerTs: DateTime(2026),
          ),
      ];
      sam(online, game: 'Halo Infinite');
      alex(away);
      await fix.show(tester, ChatMembersPage(roomId: group.id));
      expect(subtitle(tester, 'Sam'), 'Playing Halo Infinite on Xbox');
      expect(dot(tester, 'Sam'), Colors.green);
      expect(subtitle(tester, 'Alex'), 'Away on Xbox');
      expect(dot(tester, 'Alex'), Colors.orange);
      expect(dot(tester, 'Jo'), isNull);
    });

    testWidgets('a group over the limit shows no status', (tester) async {
      fill();
      group.summary.mJoinedMemberCount = 51;
      sam(online);
      await openDetails(tester);
      expect(subtitle(tester, 'Sam'), '+1 312 555 0187');
      expect(dot(tester, 'Sam'), isNull);
      expect(fix.client.fetched, isEmpty);
    });

    Finder item(String label) => find.ancestor(
      of: find.text(label),
      matching: find.byWidgetPredicate((widget) => widget is PopupMenuItem),
    );

    /// The menu row's label, and its icon.
    (String, IconData, Color?) status(WidgetTester tester) {
      final row = find.byWidgetPredicate(
        (widget) => widget.runtimeType.toString() == '_MemberStatus',
      );
      final icon = tester.widget<Icon>(
        find.descendant(of: row, matching: find.byType(Icon)),
      );
      return (
        tester
            .widgetList<Text>(
              find.descendant(of: row, matching: find.byType(Text)),
            )
            .map((text) => text.data)
            .join(),
        icon.icon!,
        icon.color,
      );
    }

    testWidgets('the menu says the status, live', (tester) async {
      fill();
      sam(online);
      await openDetails(tester);
      final scheme = Theme.of(tester.element(rows.first)).colorScheme;
      final none = (Icons.circle_outlined, scheme.onSurfaceVariant);
      void expectStatus(String label, (IconData, Color) icon) =>
          expect(status(tester), (label, icon.$1, icon.$2));
      await tester.tap(row('Sam'));
      await fix.settle(tester);
      expectStatus('Online on Xbox', (Icons.circle, Colors.green));
      sam(away, game: 'Halo');
      await fix.settle(tester);
      expectStatus('Away on Xbox', (Icons.circle, Colors.orange));
      sam(online, game: 'Halo');
      await fix.settle(tester);
      expectStatus('Playing Halo on Xbox', (Icons.circle, Colors.green));
      sam(PresenceType.offline);
      await fix.settle(tester);
      expectStatus('Offline', none);
      sam(online, game: 'Halo ' * 40);
      await fix.settle(tester);
      expectStatus('Playing ${'Halo ' * 39}Halo on Xbox', (
        Icons.circle,
        Colors.green,
      ));
      expect(tester.takeException(), isNull);
      // Hidden from here on, also while the menu is open.
      final store = MergedContactsStore.forClient(fix.client);
      await tester.runAsync(() => store.setOnlineStatus('c_sam', 'hidden'));
      await fix.settle(tester);
      expectStatus('Online status', none);
      await tester.pump(const Duration(seconds: 4));
    });

    for (final (scale, rtl) in [(1.0, false), (1.0, true), (2.0, false)]) {
      testWidgets('the menu shortens the game alone, text scale '
          '$scale${rtl ? ', right to left' : ''}', (tester) async {
        await loadAppFonts();
        final semantics = tester.ensureSemantics();
        tester.platformDispatcher.textScaleFactorTestValue = scale;
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        const game = 'The Elder Scrolls V: Skyrim Special Edition';
        fill();
        sam(online);
        await fix.show(
          tester,
          ChatDetails(roomId: group.id),
          direction: rtl ? TextDirection.rtl : null,
        );
        tester.view.physicalSize = const Size(411 * 2, 4000 * 2);
        await fix.settle(tester);
        await tester.tap(row('Sam'));
        await fix.settle(tester);
        final rowFinder = find.byWidgetPredicate(
          (widget) => widget.runtimeType.toString() == '_MemberStatus',
        );
        Finder parts() =>
            find.descendant(of: rowFinder, matching: find.byType(Text));
        RenderParagraph part(int index) => tester.renderObject<RenderParagraph>(
          find.descendant(
            of: parts().at(index),
            matching: find.byType(RichText),
          ),
        );
        final menu = find.ancestor(
          of: rowFinder,
          matching: find.byType(IntrinsicWidth),
        );
        // As wide as it needs, in the menu's steps of 56.
        if (scale == 1) {
          expect(parts(), findsOneWidget);
          expect(part(0).didExceedMaxLines, isFalse);
          expect(tester.getSize(menu).width, lessThan(240));
        }

        sam(online, game: game);
        await fix.settle(tester);
        expect(tester.takeException(), isNull);
        const whole = 'Playing $game on Xbox';
        expect(status(tester).$1, whole);
        expect(
          find.bySemanticsLabel(whole),
          findsOneWidget,
          reason: 'one label with the full text',
        );
        if (scale > 1) {
          // The fixed parts alone do not fit.
          expect(parts(), findsOneWidget);
          expect(part(0).didExceedMaxLines, isTrue);
        } else {
          expect(
            [for (final text in tester.widgetList<Text>(parts())) text.data],
            ['Playing ', game, ' on Xbox'],
          );
          expect(part(0).didExceedMaxLines, isFalse);
          expect(part(1).didExceedMaxLines, isTrue);
          expect(part(2).didExceedMaxLines, isFalse);
          for (final index in [0, 2]) {
            expect(
              part(index).size.width,
              moreOrLessEquals(
                part(index).getMaxIntrinsicWidth(double.infinity),
                epsilon: 1,
              ),
            );
          }
          final [start, middle, end] = [
            for (var i = 0; i < 3; i++) tester.getRect(parts().at(i)),
          ];
          if (rtl) {
            expect(start.left, moreOrLessEquals(middle.right, epsilon: 1));
            expect(middle.left, moreOrLessEquals(end.right, epsilon: 1));
          } else {
            expect(start.right, moreOrLessEquals(middle.left, epsilon: 1));
            expect(middle.right, moreOrLessEquals(end.left, epsilon: 1));
          }
          expect(
            start.expandToInclude(end).width,
            inInclusiveRange(180, 200.01),
          );
        }
        semantics.dispose();
      });
    }

    testWidgets('the menu shows what is known at once', (tester) async {
      fill();
      sam(online);
      await openDetails(tester);
      await tester.tap(row('Sam'));
      await tester.pump();
      expect(status(tester).$1, 'Online on Xbox');
      await fix.settle(tester);
    });

    testWidgets('the menu names no network that is the group\'s', (
      tester,
    ) async {
      group = fix.addGroup('!xgrp:x', network: 'Xbox');
      fix.linkAll({'c_sam': fix.person('0187', 'Sam')});
      fix.addMember(group, '@xbox_0187:x', 'Sam');
      group.summary.mJoinedMemberCount = 3;
      sam(online, game: 'Halo');
      await openDetails(tester);
      await tester.tap(row('Sam'));
      await fix.settle(tester);
      expect(status(tester).$1, 'Playing Halo');
    });

    testWidgets('the members page has the same menu', (tester) async {
      fill();
      fix.client.serverMembers[group.id] = [
        MatrixEvent(
          type: EventTypes.RoomMember,
          content: {'membership': 'join', 'displayname': 'Sam'},
          senderId: ghost('0187'),
          stateKey: ghost('0187'),
          eventId: r'$sam',
          originServerTs: DateTime(2026),
        ),
      ];
      sam(away);
      await fix.show(tester, ChatMembersPage(roomId: group.id));
      await tester.tap(row('Sam'));
      await fix.settle(tester);
      expect(status(tester).$1, 'Away on Xbox');
    });

    testWidgets('the menu offers the choice, which saves', (tester) async {
      fill();
      sam(online);
      await openDetails(tester);
      await tester.tap(row('Sam'));
      await fix.settle(tester);
      expect(item('Online on Xbox'), findsOneWidget);
      await tester.tap(item('Online on Xbox'));
      await fix.settle(tester);
      expect(find.text('Online status'), findsOneWidget);
      expect(find.text('Automatic'), findsOneWidget);
      expect(find.text('Whichever network has a status'), findsOneWidget);
      final sheet = find.byType(BottomSheet);
      expect(
        find.descendant(of: sheet, matching: find.text('Sam')),
        findsOneWidget,
      );
      Object? stored() =>
          ((fix
                      .client
                      .accountData[MergedContactsData.accountDataType]!
                      .content['contacts']
                  as Map)['c_sam']
              as Map)['online_status'];
      await tester.tap(find.text("Don't show"));
      await fix.settle(tester);
      expect(stored(), 'hidden');
      expect(find.text('3 other people'), findsOneWidget);
      await tester.tap(find.descendant(of: sheet, matching: find.text('Xbox')));
      await fix.settle(tester);
      expect(stored(), '!xb0187:x');
      expect(find.text('3 other people · 1 online'), findsOneWidget);
      await tester.tap(find.text('Automatic'));
      await fix.settle(tester);
      expect(stored(), isNull);
      await tester.pump(const Duration(seconds: 4));
    });

    testWidgets('the menu offers nothing to others', (tester) async {
      fill();
      fix.addChat('!im0199:x', 'Jo', ghost('0199'), 'iMessage');
      await openDetails(tester);
      for (final name in ['Jo', 'You']) {
        await tester.tap(row(name));
        await fix.settle(tester);
        expect(
          find.byWidgetPredicate((widget) => widget is PopupMenuItem),
          findsWidgets,
        );
        for (final label in ['Online status', 'Offline']) {
          expect(item(label), findsNothing);
        }
        await tester.tapAt(const Offset(2, 2));
        await fix.settle(tester);
      }
    });
  });

  testWidgets('the chat list shows nothing of it', (tester) async {
    fill();
    sam(online);
    await fix.show(
      tester,
      Scaffold(
        body: ListView(
          children: [
            ChatListItem(group, onTap: () {}),
            ChatListItem(
              fix.client.getRoomById('!xb0187:x')!,
              contact: MergedContact.ofRoom(fix.client, '!xb0187:x'),
              onTap: () {},
            ),
          ],
        ),
      ),
    );
    expect(find.byType(ChatListItem), findsNWidgets(2));
    expect(find.byType(PresenceDot), findsNothing);
    expect(find.textContaining('nline'), findsNothing);
    expect(fix.client.fetched, isEmpty);
    expect(fix.client.onPresenceChanged.listeners, 0);
  });
}
