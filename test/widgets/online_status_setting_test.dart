// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

// ignore_for_file: depend_on_referenced_packages, deprecated_member_use

import 'package:fluffychat/config/setting_keys.dart';
import 'package:fluffychat/pages/chat/chat.dart';
import 'package:fluffychat/pages/chat/chat_app_bar_title.dart';
import 'package:fluffychat/pages/chat_details/chat_details.dart';
import 'package:fluffychat/pages/chat_details/participant_list_item.dart';
import 'package:fluffychat/pages/chat_members/chat_members.dart';
import 'package:fluffychat/utils/matrix_features.dart';
import 'package:fluffychat/utils/media_browser/fake_media_browser_source.dart';
import 'package:fluffychat/utils/merged_contacts/model.dart';
import 'package:fluffychat/utils/online_status.dart';
import 'package:fluffychat/widgets/adaptive_dialogs/user_dialog.dart';
import 'package:fluffychat/widgets/avatar.dart';
import 'package:fluffychat/widgets/merged_contacts/manage_merged_contact_sheet.dart';
import 'package:fluffychat/widgets/merged_contacts/online_status_choice.dart';
import 'package:fluffychat/widgets/presence_dot.dart';
import 'package:fluffychat/widgets/settings_list.dart';
import 'package:fluffychat/widgets/settings_switch_list_tile.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:matrix/matrix.dart';

import '../pages/chat_list/chat_list_fakes.dart';
import '../pages/settings/settings_fakes.dart';
import 'online_status_harness.dart';

/// With online status off in the settings nothing of it shows or is asked
/// for, and everything open follows the switch at once.
void main() {
  late OnlineStatusFixture fix;

  setUp(() async {
    fix = await OnlineStatusFixture.create();
    ChatDetailsController.debugMediaSource = (_) => FakeMediaBrowserSource({});
  });

  tearDown(() async {
    ChatDetailsController.debugMediaSource = null;
    await OnlineStatus.setEnabled(true);
    tearDownFakeChatList(fix.client);
  });

  Future<void> turn(WidgetTester tester, bool on) async {
    await OnlineStatus.setEnabled(on);
    await fix.settle(tester);
  }

  void expectNobodyFollowed() {
    expect(fix.client.fetched, isEmpty);
    expect(fix.client.onPresenceChanged.listeners, 0);
  }

  /// Opens [page] with online status off, where [shown] must be false, and
  /// turns it on and off again.
  Future<void> expectFollows(
    WidgetTester tester,
    Widget page,
    bool Function() shown,
  ) async {
    await OnlineStatus.setEnabled(false);
    await fix.show(tester, page);
    tester.view.physicalSize = const Size(411 * 2, 2000 * 2);
    await fix.settle(tester);
    expect(shown(), isFalse, reason: 'opened while off');
    expectNobodyFollowed();
    await turn(tester, true);
    expect(shown(), isTrue, reason: 'turned on');
    await turn(tester, false);
    expect(shown(), isFalse, reason: 'turned off');
    expect(fix.client.onPresenceChanged.listeners, 0);
    await turn(tester, true);
    expect(shown(), isTrue, reason: 'turned on again');
  }

  bool has(Finder finder) => finder.evaluate().isNotEmpty;

  /// Sam, linked, and Kai, who is nobody's chat, in a group on Xbox.
  FakeChatListRoom xboxGroup() {
    final group = fix.addGroup('!xgrp:x', network: 'Xbox');
    fix.addMember(group, '@xbox_42:x', 'Sam Example');
    fix.addMember(group, '@xbox_7:x', 'Kai');
    group.summary.mJoinedMemberCount = 4;
    for (final user in ['@xbox_42:x', '@xbox_7:x']) {
      fix.setPresence(PresenceType.online, user: user);
    }
    return group;
  }

  testWidgets('a chat header', (tester) async {
    fix.link();
    fix.setPresence(PresenceType.online);
    await expectFollows(
      tester,
      const ChatPage(roomId: '!imsg:x', contactId: 'c_1'),
      () {
        final line = has(find.textContaining('Online on Xbox'));
        expect(dotColor(tester), line ? Colors.green : null);
        return line;
      },
    );
  });

  testWidgets('a group header', (tester) async {
    final group = xboxGroup();
    await expectFollows(
      tester,
      ChatPage(roomId: group.id),
      () => has(find.textContaining('2 online')),
    );
  });

  testWidgets('a linked group header', (tester) async {
    final group = xboxGroup();
    final other = fix.addGroup('!grp:x');
    other.summary.mJoinedMemberCount = 2;
    fix.link(rooms: [group.id, other.id], sendVia: other.id);
    await expectFollows(
      tester,
      ChatPage(roomId: other.id, contactId: 'c_1'),
      () => has(
        find.descendant(
          of: find.byType(OnlineStatusLine),
          matching: find.text('2 online'),
        ),
      ),
    );
  });

  testWidgets('a group\'s details', (tester) async {
    final group = xboxGroup();
    await expectFollows(tester, ChatDetails(roomId: group.id), () {
      final count = has(find.text('2 other people · 2 online'));
      expect(has(find.text('Online')), count);
      expect(
        tester
            .widgetList<PresenceDot>(find.byType(PresenceDot))
            .any((dot) => dot.color != null),
        count,
      );
      return count;
    });
  });

  testWidgets('a group\'s members', (tester) async {
    final group = xboxGroup();
    fix.client.serverMembers[group.id] = [
      MatrixEvent(
        type: EventTypes.RoomMember,
        content: {'membership': 'join', 'displayname': 'Kai'},
        senderId: '@xbox_7:x',
        stateKey: '@xbox_7:x',
        eventId: r'$kai',
        originServerTs: DateTime(2026),
      ),
    ];
    await expectFollows(
      tester,
      ChatMembersPage(roomId: group.id),
      () => has(find.text('Online')),
    );
  });

  testWidgets('the member menu', (tester) async {
    final group = xboxGroup();
    fix.link();
    await OnlineStatus.setEnabled(false);
    await fix.show(tester, ChatDetails(roomId: group.id));
    tester.view.physicalSize = const Size(411 * 2, 2000 * 2);
    await fix.settle(tester);
    final row = find.ancestor(
      of: find.text('Sam Example'),
      matching: find.byType(ParticipantListItem),
    );
    for (final on in [false, true]) {
      await turn(tester, on);
      await tester.tap(row);
      await fix.settle(tester);
      expect(
        has(find.byWidgetPredicate((widget) => widget is PopupMenuItem)),
        isTrue,
      );
      expect(
        has(
          find.byWidgetPredicate(
            (widget) => widget.runtimeType.toString() == '_MemberStatus',
          ),
        ),
        on,
      );
      await tester.tapAt(const Offset(2, 2));
      await fix.settle(tester);
    }
  });

  testWidgets('Manage contact, which keeps the choice', (tester) async {
    fix.link(onlineStatus: '!xbox:x');
    await expectFollows(
      tester,
      const ManageMergedContactSheet(contactId: 'c_1'),
      () => has(find.text('Online status')),
    );
    expect(
      ((fix
                  .client
                  .accountData[MergedContactsData.accountDataType]!
                  .content['contacts']
              as Map)['c_1']
          as Map)['online_status'],
      '!xbox:x',
    );
    expect(
      tester
          .widget<RadioGroup<String>>(find.byType(RadioGroup<String>).last)
          .groupValue,
      '!xbox:x',
    );
  });

  testWidgets('the choice opened from a member', (tester) async {
    fix.link();
    await expectFollows(
      tester,
      Scaffold(
        body: OnlineStatusSheet(client: fix.client, contactId: 'c_1'),
      ),
      () => has(find.byType(OnlineStatusChoice)),
    );
  });

  testWidgets('a Matrix avatar', (tester) async {
    await MatrixFeatures.forClient(
      fix.client,
    ).setOverride(MatrixFeature.status, MatrixFeatureOverride.show);
    fix.setPresence(PresenceType.online, user: '@ann:matrix.org');
    await expectFollows(
      tester,
      const Scaffold(body: Avatar(presenceUserId: '@ann:matrix.org')),
      () => has(
        find.byWidgetPredicate(
          (widget) =>
              widget is Container &&
              widget.decoration is BoxDecoration &&
              (widget.decoration! as BoxDecoration).color == Colors.green,
        ),
      ),
    );
  });

  testWidgets('a profile, which shows the rest', (tester) async {
    fix.client.presences['@ann:matrix.org'] = CachedPresence(
      PresenceType.online,
      null,
      null,
      true,
      '@ann:matrix.org',
    );
    await expectFollows(
      tester,
      UserDialog(Profile(userId: '@ann:matrix.org', displayName: 'Ann')),
      () {
        expect(find.text('Ann'), findsOneWidget);
        return has(find.text('Currently active'));
      },
    );
  });

  testWidgets('the switch, after read receipts, tells open screens', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(500, 6000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final client = (await tester.runAsync(
      () => setUpFakeSettings('online status switch'),
    ))!;
    await pumpFakeSettings(
      tester,
      client,
      fakeSettingsRouter('/rooms/settings/security'),
    );
    final labels = [
      for (final tile in tester.widgetList<SettingsSwitchListTile>(
        find.byType(SettingsSwitchListTile),
      ))
        tile.setting,
    ];
    expect(
      labels.indexOf(AppSettings.onlineStatus),
      labels.indexOf(AppSettings.sendPublicReadReceipts) + 1,
    );
    var told = 0;
    void count() => told++;
    OnlineStatus.changes.addListener(count);
    for (final (i, on) in [false, true].indexed) {
      await tester.tap(find.text('Online status'));
      await tester.pumpAndSettle();
      expect(OnlineStatus.isEnabled, on);
      expect(told, i + 1);
      final tile = find.ancestor(
        of: find.text('Online status'),
        matching: find.byType(SettingsSwitchTile),
      );
      expect(tester.widget<SettingsSwitchTile>(tile).value, on);
    }
    OnlineStatus.changes.removeListener(count);
    await finishFakeSettings(tester, client);
  });
}
