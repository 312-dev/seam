// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:fluffychat/config/setting_keys.dart';
import 'package:fluffychat/pages/chat/chat.dart';
import 'package:fluffychat/utils/merged_contacts/store.dart';
import 'package:fluffychat/widgets/avatar.dart';
import 'package:fluffychat/widgets/group_avatar.dart';
import 'package:fluffychat/widgets/merged_contacts/network_badges.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:matrix/matrix.dart';

import '../pages/chat_list/chat_list_fakes.dart';
import 'join_chat_harness.dart';

/// Joining any chat to the open one through the header's dashed plus.
void main() {
  late JoinFixture fix;
  late MergedContactsStore store;

  setUp(() async {
    fix = await JoinFixture.create();
    store = fix.store;
  });
  tearDown(() => tearDownFakeChatList(fix.client));

  Finder row(String roomId) => find.byKey(ValueKey('join-$roomId'));
  // A subclass on this platform, so not by type.
  final dialog = find.byWidgetPredicate((w) => w is AlertDialog);

  /// Checks that the open "Same group?" holds the two groups' [names] (with
  /// their networks) and one line about joining, and nothing else: no
  /// reasons, no people, no chats listed one by one (no bullets at all).
  void expectPlainGroupQuestion(List<String> names) {
    expect(find.text('Same group?'), findsOneWidget);
    for (final name in names) {
      expect(find.text(name), findsOneWidget, reason: name);
    }
    expect(
      find.text(
        'Their messages will show together. You can separate them later.',
      ),
      findsOneWidget,
    );
    expect(find.descendant(of: dialog, matching: find.text('•')), findsNothing);
    for (final text in [
      'names are different',
      'No name to compare',
      'not the same group',
      'In both',
      'also has',
      'known to be in both',
      'will be added',
      'one conversation',
    ]) {
      expect(find.textContaining(text), findsNothing, reason: text);
    }
  }

  /// The networks badged on the question's two avatars, current side
  /// first, each badge checked to sit in its avatar's bottom right corner.
  List<String> dialogBadges(WidgetTester tester) {
    final badges = find.descendant(
      of: dialog,
      matching: find.byType(NetworkBadges),
    );
    final avatars = find.descendant(
      of: dialog,
      matching: find.byWidgetPredicate(
        (w) => '${w.key}'.contains('join-avatar-'),
      ),
    );
    expect(badges, findsNWidgets(2));
    expect(avatars, findsNWidgets(2));
    for (var i = 0; i < 2; i++) {
      final avatar = tester.getRect(avatars.at(i));
      final corner = tester.getRect(badges.at(i));
      expect(corner.right, closeTo(avatar.right + 4, 2));
      expect(corner.bottom, closeTo(avatar.bottom + 4, 2));
    }
    return [
      for (final badge in tester.widgetList<NetworkBadges>(badges))
        for (final network in badge.distinct) network.name,
    ];
  }

  String nextRoom(WidgetTester tester) => tester
      .state<ChatController>(find.byType(ChatPageWithRoom))
      .composerRoom
      .id;

  Set<String>? roomsOfNick() => store.contactForRoom('!nick:x')?.rooms.toSet();

  testWidgets('the plus opens the sheet with nothing to suggest', (
    tester,
  ) async {
    await fix.open(tester);
    await fix.tapPlus(tester);
    expect(dialog, findsNothing);
    expect(find.byType(SearchBar), findsOneWidget);
    expect(find.text('Add a chat to Nick Andrist'), findsOneWidget);
    expect(find.text('No suggestions'), findsOneWidget);
    expect(find.text('Suggested'), findsNothing);
    final field = tester.widget<EditableText>(
      find.descendant(
        of: find.byType(SearchBar),
        matching: find.byType(EditableText),
      ),
    );
    expect(field.focusNode.hasFocus, isFalse);
  });

  testWidgets('a suggested chat says why and joins straight away', (
    tester,
  ) async {
    fix.addNicksSms();
    await fix.open(tester);
    expect(nextRoom(tester), '!nick:x');
    await fix.tapPlus(tester);
    expect(find.text('Suggested'), findsOneWidget);
    expect(find.text('Google Messages, same number'), findsOneWidget);
    await fix.tapText(tester, 'Add');
    expect(dialog, findsNothing);
    expect(roomsOfNick(), {'!nick:x', '!sms:x'});
    expect(nextRoom(tester), '!nick:x');
  });

  for (final badges in [true, false]) {
    testWidgets('a row has its network in the avatar\'s corner'
        '${badges ? '' : ', though the chat list shows none'}', (tester) async {
      await AppSettings.chatListNetworkBadges.setItem(badges);
      fix.addNicksSms();
      await fix.open(tester);
      await fix.tapPlus(tester);
      final badge = find.descendant(
        of: row('!sms:x'),
        matching: find.byType(NetworkBadges),
      );
      expect(badge, findsOneWidget);
      expect(tester.widget<NetworkBadges>(badge).distinct.map((n) => n.name), [
        'Google Messages',
      ]);
      final avatar = tester.getRect(
        find.descendant(of: row('!sms:x'), matching: find.byType(Avatar)).first,
      );
      final corner = tester.getRect(badge);
      expect(corner.center.dx, greaterThan(avatar.center.dx));
      expect(corner.center.dy, greaterThan(avatar.center.dy));
      expect(corner.right, closeTo(avatar.right, 6));
      expect(corner.bottom, closeTo(avatar.bottom, 6));
    });
  }

  testWidgets('a query lists every chat of the kind that matches', (
    tester,
  ) async {
    fix.add('!group:x', 'Shadow group', 'Xbox');
    addFakeChat(fix.client, '!plain:x', 'Shadow Matrix', partner: '@s:x');
    await fix.open(tester);
    await fix.tapPlus(tester);
    await fix.search(tester, 'SHADOW');
    expect(find.text('All chats'), findsOneWidget);
    expect(row('!wolf:x'), findsOneWidget);
    expect(row('!mia:x'), findsOneWidget);
    expect(find.text('Shadow group'), findsNothing);
    expect(find.text('Shadow Matrix'), findsNothing);
    for (final (query, found) in [
      ('mia@x', '!mia:x'),
      ('xbox_1', '!wolf:x'),
      ('zzz', null),
      ('nick', null),
    ]) {
      await fix.search(tester, query);
      expect(
        find.byWidgetPredicate(
          (w) => w is ListTile && '${w.key}'.contains('join-'),
        ),
        found == null ? findsNothing : findsOneWidget,
        reason: query,
      );
      if (found != null) expect(row(found), findsOneWidget);
    }
    expect(find.text('No chats found'), findsOneWidget);
    await tester.tap(find.byTooltip('Clear'));
    await fix.settle(tester);
    expect(find.text('No suggestions'), findsOneWidget);
  });

  testWidgets('a number is found however it is written', (tester) async {
    final sms = fix.addNicksSms();
    await fix.open(tester);
    await fix.tapPlus(tester);
    await fix.search(tester, '(404) 555-0101');
    expect(row(sms.id), findsOneWidget);
  });

  testWidgets('a chat on a network already there is greyed', (tester) async {
    await fix.open(tester);
    await fix.tapPlus(tester);
    await fix.search(tester, 'mia');
    expect(find.text('Nick already has an iMessage chat'), findsOneWidget);
    expect(tester.widget<ListTile>(row('!mia:x')).enabled, isFalse);
    expect(find.text('Add'), findsNothing);
    await tester.tap(row('!mia:x'), warnIfMissed: false);
    await fix.settle(tester);
    expect(dialog, findsNothing);
    expect(find.byType(SearchBar), findsOneWidget);
  });

  Future<void> askAboutWolf(WidgetTester tester) async {
    await fix.open(tester);
    await fix.tapPlus(tester);
    await fix.search(tester, 'wolf');
    await tester.tap(find.text('Add'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 600));
  }

  testWidgets('an unlikely pair is asked about, with the real reasons', (
    tester,
  ) async {
    await askAboutWolf(tester);
    for (final text in [
      'Same person?',
      'Nick Andrist (iMessage)',
      'ShadowWolf88 (Xbox)',
      'Their names are different',
      'No phone number or email to compare',
      'Their messages will show together as one conversation, and your ' +
          'replies may go to either one. You can separate them later.',
    ]) {
      expect(find.text(text), findsOneWidget, reason: text);
    }
    expect(find.text('No phone number or email in common'), findsNothing);
    await fix.tapText(tester, 'Same person');
    expect(roomsOfNick(), {'!nick:x', '!wolf:x'});
    expect(store.contactForRoom('!nick:x')!.identifier, isNull);
    expect(nextRoom(tester), '!nick:x');
    expect(
      fix.router.routerDelegate.currentConfiguration.uri.path,
      '/rooms/contact/${store.contactForRoom('!nick:x')!.id}',
    );
  });

  for (final (how, act) in <(String, Future<void> Function(WidgetTester))>[
    ('Cancel', (tester) => tester.tap(find.text('Cancel'))),
    ('the scrim', (tester) => tester.tapAt(const Offset(195, 20))),
    ('back', (tester) => tester.binding.handlePopRoute().then((_) {})),
    (
      'Escape',
      (tester) => tester.sendKeyEvent(LogicalKeyboardKey.escape).then((_) {}),
    ),
  ]) {
    testWidgets('$how merges nothing and keeps the sheet', (tester) async {
      await askAboutWolf(tester);
      await act(tester);
      await fix.settle(tester);
      expect(dialog, findsNothing);
      expect(find.byType(SearchBar), findsOneWidget);
      expect(fix.client.accountDataWrites, isEmpty);
      // And can be asked again.
      await tester.tap(find.text('Add'));
      await fix.settle(tester);
      expect(dialog, findsOneWidget);
    });
  }

  testWidgets('Enter confirms nothing by itself', (tester) async {
    await askAboutWolf(tester);
    for (final key in [LogicalKeyboardKey.enter, LogicalKeyboardKey.space]) {
      await tester.sendKeyEvent(key);
      await fix.settle(tester);
    }
    expect(fix.client.accountDataWrites, isEmpty);
    expect(dialog, findsOneWidget);
  });

  testWidgets('the second press of a double press does not confirm', (
    tester,
  ) async {
    await fix.open(tester);
    await fix.tapPlus(tester);
    await fix.search(tester, 'wolf');
    await tester.tap(find.text('Add'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 250));
    await tester.tap(find.text('Same person'));
    await fix.settle(tester);
    expect(dialog, findsOneWidget);
    expect(fix.client.accountDataWrites, isEmpty);
    await fix.tapText(tester, 'Same person');
    expect(roomsOfNick(), {'!nick:x', '!wolf:x'});
  });

  testWidgets('a double press on a likely chat closes only the sheet', (
    tester,
  ) async {
    fix.addNicksSms();
    await fix.open(tester);
    await fix.tapPlus(tester);
    final add = tester.widget<FilledButton>(
      find.ancestor(of: find.text('Add'), matching: find.byType(FilledButton)),
    );
    add.onPressed!();
    add.onPressed!();
    await fix.settle(tester);
    await tester.pump(const Duration(seconds: 4));
    expect(find.byType(ChatPageWithRoom), findsOneWidget);
    expect(roomsOfNick(), {'!nick:x', '!sms:x'});
  });

  testWidgets('a network taken while the dialog is open stops the join', (
    tester,
  ) async {
    await askAboutWolf(tester);
    final other = fix.add('!xb2:x', 'Nick', 'Xbox', partner: '@xbox_2:x');
    await store.merge(['!nick:x', other.id]);
    final writes = fix.client.accountDataWrites.length;
    await fix.tapText(tester, 'Same person');
    expect(roomsOfNick(), {'!nick:x', '!xb2:x'});
    expect(fix.client.accountDataWrites, hasLength(writes));
    expect(
      find.text('These chats have changed, so nothing was added. Try again.'),
      findsOneWidget,
    );
  });

  group('a chat of another contact', () {
    setUp(() async {
      final sms = fix.add(
        '!wolfsms:x',
        'Jordan Reyes',
        'Google Messages',
        partner: '@gmessages_tel=3a+14045550199:x',
      );
      await store.merge(['!wolf:x', sms.id], name: 'Jordan');
      await store.loaded;
    });

    testWidgets('is asked about with every chat that comes along', (
      tester,
    ) async {
      await fix.open(tester);
      await fix.tapPlus(tester);
      await fix.search(tester, 'reyes');
      expect(find.text('Jordan'), findsOneWidget);
      expect(find.text('Xbox, Google Messages'), findsOneWidget);
      await tester.tap(find.text('Add'));
      await fix.settle(tester);
      for (final text in [
        "All of Jordan's chats will be added:",
        'ShadowWolf88 (Xbox)',
        'Jordan Reyes (Google Messages)',
        'No phone number or email in common',
      ]) {
        expect(find.text(text), findsOneWidget, reason: text);
      }
      await fix.tapText(tester, 'Same person');
      expect(roomsOfNick(), {'!nick:x', '!wolf:x', '!wolfsms:x'});
    });

    testWidgets('is greyed when it shares a network', (tester) async {
      await store.merge(['!nick:x', fix.addNicksSms().id]);
      await fix.open(tester);
      await fix.tapPlus(tester);
      await fix.search(tester, 'wolf');
      expect(
        find.text('Nick already has a Google Messages chat'),
        findsOneWidget,
      );
      expect(find.text('Add'), findsNothing);
    });
  });

  group('a greyed merged contact', () {
    setUp(() async {
      final drew = fix.add(
        '!drewxb:x',
        'Drewster2461',
        'Xbox',
        partner: '@xbox_drew:x',
      );
      final jackets = fix.add(
        '!jackets:x',
        'yelowjackets',
        'Xbox',
        partner: '@xbox_jackets:x',
      );
      await store.merge([drew.id, jackets.id]);
      await store.loaded;
    });

    Future<void> showJackets(WidgetTester tester) async {
      await fix.open(tester);
      await fix.tapPlus(tester);
      await fix.search(tester, 'yelowjacke');
      expect(find.text('Has two Xbox chats'), findsOneWidget);
      expect(find.text('Add'), findsNothing);
    }

    testWidgets('asks to unmerge it when tapped', (tester) async {
      await showJackets(tester);
      await tester.tap(find.text('Has two Xbox chats'));
      await fix.settle(tester);
      expect(dialog, findsOneWidget);
      expect(find.text('Unmerge Drewster2461?'), findsOneWidget);
    });

    testWidgets('unmerged, lists its chats that match one by one', (
      tester,
    ) async {
      await showJackets(tester);
      await tester.tap(find.text('Has two Xbox chats'));
      await fix.settle(tester);
      await fix.tapText(tester, 'Unmerge');
      expect(store.contactForRoom('!jackets:x'), isNull);
      expect(store.contactForRoom('!drewxb:x'), isNull);
      // Only the chat the search matches, and Nick has no Xbox chat yet.
      expect(row('!jackets:x'), findsOneWidget);
      expect(row('!drewxb:x'), findsNothing);
      expect(tester.widget<ListTile>(row('!jackets:x')).enabled, isTrue);
      expect(find.text('Add'), findsOneWidget);
      await fix.tapText(tester, 'Add');
      // Nothing in common with Nick, so the join is asked about as usual.
      await fix.tapText(tester, 'Same person');
      expect(roomsOfNick(), {'!nick:x', '!jackets:x'});
    });

    testWidgets('cancelled, stays merged and greyed', (tester) async {
      await showJackets(tester);
      await tester.tap(find.text('Has two Xbox chats'));
      await fix.settle(tester);
      await fix.tapText(tester, 'Cancel');
      expect(dialog, findsNothing);
      expect(store.contactForRoom('!jackets:x')?.rooms, [
        '!drewxb:x',
        '!jackets:x',
      ]);
      expect(find.text('Has two Xbox chats'), findsOneWidget);
      expect(find.text('Add'), findsNothing);
    });

    testWidgets('on a network the chat has, splits so the rest can join', (
      tester,
    ) async {
      final sms = fix.add(
        '!wolfsms:x',
        'Jordan Reyes',
        'Google Messages',
        partner: '@gmessages_tel=3a+14045550199:x',
      );
      await store.merge(['!wolf:x', sms.id], name: 'Jordan');
      await store.merge(['!nick:x', fix.addNicksSms().id]);
      await fix.open(tester);
      await fix.tapPlus(tester);
      await fix.search(tester, 'wolf');
      await tester.tap(find.text('Nick already has a Google Messages chat'));
      await fix.settle(tester);
      await fix.tapText(tester, 'Unmerge');
      expect(store.contactForRoom('!wolf:x'), isNull);
      expect(tester.widget<ListTile>(row('!wolf:x')).enabled, isTrue);
      expect(find.text('Add'), findsOneWidget);
    });
  });

  group('the unmerge question names the contact and its chats', () {
    const tail = ' will show as separate chats again. No messages are lost.';

    /// [names] as Xbox chats merged into one contact, found by "zz" from
    /// Nick's chat; returns after tapping the greyed contact.
    Future<void> ask(
      WidgetTester tester,
      List<String> names, {
      String? name,
    }) async {
      await store.merge([
        for (final (i, chat) in names.indexed)
          fix.add('!xb$i:x', '${chat}zz', 'Xbox', partner: '@xbox_$i:x').id,
      ], name: name);
      await fix.open(tester);
      await fix.tapPlus(tester);
      await fix.search(tester, 'zz');
      await tester.tap(find.text('Has two Xbox chats'));
      await fix.settle(tester);
    }

    testWidgets('two chats', (tester) async {
      await ask(tester, ['Drewster', 'yelowjackets']);
      expect(find.text('Unmerge Drewsterzz?'), findsOneWidget);
      expect(find.text('Drewsterzz and yelowjacketszz$tail'), findsOneWidget);
    });

    testWidgets('three chats', (tester) async {
      await ask(tester, ['Drewster', 'runnerkid', 'yelowjackets']);
      expect(find.text('Unmerge Drewsterzz?'), findsOneWidget);
      expect(
        find.text('Drewsterzz, runnerkidzz and yelowjacketszz$tail'),
        findsOneWidget,
      );
    });

    testWidgets('five chats, under the name the user gave', (tester) async {
      await ask(tester, [
        'Drewster',
        'runnerkid',
        'yelowjackets',
        'pixelpanda',
        'zerocool',
      ], name: 'Drew');
      expect(find.text('Unmerge Drew?'), findsOneWidget);
      expect(
        find.text('Drewsterzz, runnerkidzz and 3 more$tail'),
        findsOneWidget,
      );
    });

    testWidgets('chats with one name say their networks', (tester) async {
      await store.merge(['!nick:x', fix.addNicksSms().id]);
      await fix.open(tester, room: '!mia:x');
      await fix.tapPlus(tester);
      await fix.search(tester, 'andrist');
      await tester.tap(find.text('Mia already has an iMessage chat'));
      await fix.settle(tester);
      expect(find.text('Unmerge Nick Andrist?'), findsOneWidget);
      expect(
        find.text(
          'Nick Andrist (iMessage) and Nick Andrist (Google Messages)$tail',
        ),
        findsOneWidget,
      );
    });
  });

  testWidgets('groups are asked about by name', (tester) async {
    fix.add('!g1:x', 'Weekend crew', 'iMessage');
    fix.add('!g2:x', 'Lake house', 'Xbox');
    await fix.open(tester, room: '!g1:x');
    await fix.tapPlus(tester);
    await fix.search(tester, 'lake');
    await tester.tap(find.text('Add'));
    await fix.settle(tester);
    expectPlainGroupQuestion(['Weekend crew (iMessage)', 'Lake house (Xbox)']);
    expect(find.textContaining('phone number'), findsNothing);
    await fix.tapText(tester, 'Same group');
    expect(store.contactForRoom('!g1:x')!.rooms, ['!g1:x', '!g2:x']);
  });

  group('an Xbox group DM in a group\'s sheet', () {
    final shown = find.byWidgetPredicate(
      (w) => w is ListTile && '${w.key}'.contains('join-'),
    );

    Future<void> squadAndXbox({
      bool listed = false,
      bool twice = false,
      bool linked = false,
    }) async {
      await fix.squadAndXbox(listed: listed, twice: twice, linked: linked);
      store = fix.store;
    }

    for (final listed in [false, true]) {
      testWidgets('is listed${listed ? ', though m.direct lists it' : ''}', (
        tester,
      ) async {
        await squadAndXbox(listed: listed);
        await fix.open(tester, room: '!squad:x');
        await fix.tapPlus(tester);
        await fix.search(tester, 'yelow');
        expect(row('!xg:x'), findsOneWidget);
        expect(
          find.text('Group with Drewster2461, yelowjackets, runnerkid777'),
          findsOneWidget,
        );
        expect(tester.widget<ListTile>(row('!xg:x')).enabled, isTrue);
        expect(
          find.descendant(of: row('!xg:x'), matching: find.byType(GroupAvatar)),
          findsOneWidget,
          reason: 'a group shows its members, not initials',
        );
        expect(find.text('Add'), findsOneWidget);
        expect(row('!yelow:x'), findsNothing, reason: 'one-to-one');
      });
    }

    testWidgets('two with the same people join as one', (tester) async {
      await squadAndXbox(twice: true);
      await fix.open(tester, room: '!squad:x');
      await fix.tapPlus(tester);
      await fix.search(tester, 'yelow');
      expect(shown, findsOneWidget);
      expect(
        find.text('Drewster2461, runnerkid777, yelowjackets'),
        findsOneWidget,
      );
      expect(find.text('Has two Xbox chats'), findsNothing);
      await fix.tapText(tester, 'Add');
      expect(find.text('Same group?'), findsOneWidget);
      await fix.tapText(tester, 'Same group');
      expect(store.contactForRoom('!squad:x')?.rooms.toSet(), {
        '!squad:x',
        '!xg:x',
        '!xg2:x',
      });
    });

    testWidgets('is suggested by the people it shares once Drew is linked', (
      tester,
    ) async {
      await squadAndXbox(twice: true, linked: true);
      await fix.open(tester, room: '!squad:x');
      await fix.tapPlus(tester);
      expect(find.text('Suggested'), findsOneWidget);
      expect(shown, findsOneWidget);
      expect(
        find.text('Drewster2461, runnerkid777, yelowjackets'),
        findsOneWidget,
      );
      expect(
        find.descendant(of: shown, matching: find.byType(GroupAvatar)),
        findsOneWidget,
      );
      expect(tester.widget<ListTile>(shown).subtitle, isNull);
      expect(find.textContaining('in common'), findsNothing);
      expect(find.text('Add'), findsOneWidget);
    });

    testWidgets('a group suggested by name shows its members', (tester) async {
      fix.addBridgedGroup('!gm:x', 'Google Messages', {
        '@gmessages_tel=3a+14045550142:x': 'Drew',
        '@gmessages_tel=3a+14045550101:x': 'Nick',
      }, name: 'Squad Goals');
      await squadAndXbox();
      await fix.open(tester, room: '!squad:x');
      await fix.tapPlus(tester);
      expect(find.text('Google Messages, same name'), findsOneWidget);
      expect(
        find.descendant(of: row('!gm:x'), matching: find.byType(GroupAvatar)),
        findsOneWidget,
      );
    });

    testWidgets('is not suggested while no one is known to be in both', (
      tester,
    ) async {
      await squadAndXbox(twice: true);
      await fix.open(tester, room: '!squad:x');
      await fix.tapPlus(tester);
      expect(find.text('No suggestions'), findsOneWidget);
    });

    testWidgets('the question names the two groups and nothing more', (
      tester,
    ) async {
      await squadAndXbox(twice: true, linked: true);
      await fix.open(tester, room: '!squad:x');
      await fix.tapPlus(tester);
      await fix.tapText(tester, 'Add');
      expectPlainGroupQuestion([
        'Squad Goals (iMessage)',
        'Drewster2461, runnerkid777, yelowjackets (Xbox)',
      ]);
      expect(
        find.descendant(of: dialog, matching: find.byType(GroupAvatar)),
        findsNWidgets(2),
        reason: 'both groups show their members, not initials',
      );
      expect(dialogBadges(tester), ['iMessage', 'Xbox']);
    });

    testWidgets('unlinked, the question says nothing about people either', (
      tester,
    ) async {
      await squadAndXbox(twice: true);
      await fix.open(tester, room: '!squad:x');
      await fix.tapPlus(tester);
      await fix.search(tester, 'yelow');
      await fix.tapText(tester, 'Add');
      expectPlainGroupQuestion([
        'Squad Goals (iMessage)',
        'Drewster2461, runnerkid777, yelowjackets (Xbox)',
      ]);
    });
  });

  testWidgets('a pair marked as different people is asked about', (
    tester,
  ) async {
    fix.addNicksSms();
    await store.dismissSuggestion('!nick:x', '!sms:x');
    await fix.open(tester);
    await fix.tapPlus(tester);
    await tester.tap(find.text('Add'));
    await fix.settle(tester);
    expect(find.text('You said they are not the same person'), findsOneWidget);
    expect(find.text('Their names are different'), findsNothing);
    expect(
      find.descendant(of: dialog, matching: find.byType(GroupAvatar)),
      findsNothing,
    );
    expect(dialogBadges(tester), ['iMessage', 'Google Messages']);
    expect(store.stored.dismissedSuggestions, hasLength(1));
    await fix.tapText(tester, 'Same person');
    expect(store.stored.dismissedSuggestions, isEmpty);
    expect(roomsOfNick(), {'!nick:x', '!sms:x'});
  });

  testWidgets('the sheet stays above the keyboard', (tester) async {
    for (var i = 0; i < 30; i++) {
      fix.add('!c$i:x', 'Shadow $i', 'Xbox', partner: '@xbox_c$i:x');
    }
    await fix.open(tester);
    await fix.tapPlus(tester);
    await fix.search(tester, 'shadow');
    tester.view.viewInsets = const FakeViewPadding(bottom: 600);
    await fix.settle(tester);
    expect(tester.takeException(), isNull);
    final list = find.ancestor(
      of: row('!wolf:x'),
      matching: find.byType(ListView),
    );
    expect(tester.getRect(list).bottom, lessThanOrEqualTo(844 - 300));
    expect(tester.getRect(find.byType(SearchBar)).top, greaterThan(0));
    expect(row('!wolf:x').hitTestable(), findsOneWidget);
    // Built as needed, not all at once.
    expect(row('!c29:x'), findsNothing);
  });

  testWidgets('a wide window shows a dialog', (tester) async {
    await fix.open(tester, size: const Size(1200, 800));
    await fix.tapPlus(tester);
    expect(find.byType(BottomSheet), findsNothing);
    expect(tester.getSize(find.byType(SearchBar)).width, lessThan(480));
  });

  testWidgets('a chat left while the sheet is open is not joined', (
    tester,
  ) async {
    await fix.open(tester);
    await fix.tapPlus(tester);
    await fix.search(tester, 'wolf');
    fix.wolf.membership = Membership.leave;
    await tester.tap(find.text('Add'));
    await fix.settle(tester);
    expect(dialog, findsNothing);
    expect(row('!wolf:x'), findsNothing);
    expect(fix.client.accountDataWrites, isEmpty);
  });
}
