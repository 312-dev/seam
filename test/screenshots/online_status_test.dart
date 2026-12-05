// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

// Renders the online status in chat headers, a group's details, the contact's
// sheet and the privacy settings, dark theme at phone size, to PNG files under build/online_status:
//
//   flutter test test/screenshots/online_status_test.dart

import 'dart:io';
import 'dart:ui' as ui;

import 'package:fluffychat/config/themes.dart';
import 'package:fluffychat/pages/chat/chat.dart';
import 'package:fluffychat/pages/chat/events/sender_online_status.dart';
import 'package:fluffychat/pages/chat_details/chat_details.dart';
import 'package:fluffychat/pages/chat_details/participant_list_item.dart';
import 'package:fluffychat/pages/chat_members/chat_members.dart';
import 'package:fluffychat/utils/account_config.dart';
import 'package:fluffychat/utils/media_browser/fake_media_browser_source.dart';
import 'package:fluffychat/utils/online_status.dart';
import 'package:fluffychat/widgets/avatar.dart';
import 'package:fluffychat/widgets/merged_contacts/manage_merged_contact_sheet.dart';
import 'package:fluffychat/widgets/mxc_image.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:matrix/matrix.dart';

import '../pages/chat_list/chat_list_fakes.dart';
import '../pages/settings/settings_fakes.dart';
import '../widgets/online_status_harness.dart';

final _out = Directory('build/online_status');

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    _out.createSync(recursive: true);
    await loadAppFonts();
  });

  final key = GlobalKey();

  /// The whole screen, menus and sheets included.
  Future<void> capture(WidgetTester tester, String name) async {
    final view = tester.binding.renderViews.first;
    final layer = view.debugLayer! as OffsetLayer;
    await tester.runAsync(() async {
      final image = await layer.toImage(Offset.zero & (view.size * 2));
      final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
      File(
        '${_out.path}/$name.png',
      ).writeAsBytesSync(bytes!.buffer.asUint8List());
      image.dispose();
    });
  }

  const online = PresenceType.online;
  for (final (file, type, status, choice, sendVia, name, scrolled) in [
    ('online', online, null, null, '!xbox:x', 'Sam Example', true),
    ('online_flat', online, null, null, '!xbox:x', 'Sam Example', false),
    (
      'away',
      PresenceType.unavailable,
      null,
      null,
      '!xbox:x',
      'Sam Example',
      true,
    ),
    ('playing', online, 'Halo Infinite', null, '!xbox:x', 'Sam Example', true),
    (
      'playing_long',
      online,
      'The Elder Scrolls V: Skyrim Special Edition Anniversary Upgrade',
      null,
      '!xbox:x',
      'Samantha Alexandra Example-Featherstone',
      true,
    ),
    ('pinned', online, null, '!xbox:x', '!imsg:x', 'Sam Example', true),
    (
      'pinned_playing',
      online,
      'Halo Infinite',
      '!xbox:x',
      '!imsg:x',
      'Sam Example',
      true,
    ),
    (
      'offline',
      PresenceType.offline,
      null,
      null,
      '!xbox:x',
      'Sam Example',
      true,
    ),
    ('hidden', online, null, 'hidden', '!xbox:x', 'Sam Example', true),
    ('elsewhere', online, null, null, '!imsg:x', 'Sam Example', true),
  ]) {
    testWidgets('header $file', (tester) async {
      final sam = (await tester.runAsync(
        () => OnlineStatusFixture.create(name: name),
      ))!;
      addTearDown(() => tearDownFakeChatList(sam.client));
      for (final room in [sam.imessage, sam.xbox]) {
        room.setMessages([
          for (var i = 0; i < (scrolled ? 30 : 2); i++) 'message $i',
        ], partner: room.directChatMatrixID!);
      }
      sam.link(onlineStatus: choice, sendVia: sendVia);
      sam.setPresence(type, status: status);
      await sam.show(
        tester,
        RepaintBoundary(
          key: key,
          child: const ChatPage(roomId: '!imsg:x', contactId: 'c_1'),
        ),
      );
      await capture(tester, 'header_$file');
    });
  }

  testWidgets('header single room', (tester) async {
    final sam = (await tester.runAsync(OnlineStatusFixture.create))!;
    addTearDown(() => tearDownFakeChatList(sam.client));
    sam.link();
    sam.setPresence(online);
    await sam.show(
      tester,
      RepaintBoundary(
        key: key,
        child: const ChatPage(roomId: '!xbox:x'),
      ),
    );
    await capture(tester, 'header_single_room');
  });

  for (final choice in [null, '!xbox:x']) {
    testWidgets('manage sheet $choice', (tester) async {
      final sam = (await tester.runAsync(OnlineStatusFixture.create))!;
      addTearDown(() => tearDownFakeChatList(sam.client));
      sam.link(onlineStatus: choice);
      await sam.show(
        tester,
        RepaintBoundary(
          key: key,
          child: const ManageMergedContactSheet(contactId: 'c_1'),
        ),
      );
      tester.view.physicalSize = const Size(411 * 2, 1100 * 2);
      await sam.settle(tester);
      await capture(
        tester,
        choice == null ? 'manage_default' : 'manage_pinned',
      );
    });
  }

  Future<(OnlineStatusFixture, Room)> game(
    WidgetTester tester, {
    required int onlinePeople,
  }) async {
    ChatDetailsController.debugMediaSource = (_) => FakeMediaBrowserSource({});
    addTearDown(() => ChatDetailsController.debugMediaSource = null);
    final fix = (await tester.runAsync(OnlineStatusFixture.create))!;
    addTearDown(() => tearDownFakeChatList(fix.client));
    final group = fix.addGroup('!grp:x');
    fix.linkAll({
      'c_sam': fix.person('0187', 'Sam Example'),
      'c_alex': fix.person('0142', 'Alex Example'),
    });
    addFakeSpace(fix.client, '!sp-im2:x', 'iMessage', [
      group.id,
      '!im0187:x',
      '!im0142:x',
    ]);
    addFakeSpace(fix.client, '!sp-xb2:x', 'Xbox', ['!xb0187:x', '!xb0142:x']);
    for (final (number, name) in [
      ('0187', 'Sam Example'),
      ('0142', 'Alex Example'),
      ('0199', 'Jo Example'),
    ]) {
      fix.addMember(group, OnlineStatusFixture.iMessageOf(number), name);
    }
    group.summary.mJoinedMemberCount = 5;
    group.setMessages([
      for (var i = 0; i < 30; i++) 'message $i',
    ], partner: OnlineStatusFixture.iMessageOf('0187'));
    if (onlinePeople > 0) {
      fix.setPresence(online, status: 'Halo Infinite', user: '@xbox_0187:x');
    }
    if (onlinePeople > 1) fix.setPresence(online, user: '@xbox_0142:x');
    return (fix, group);
  }

  for (final people in [0, 1, 2]) {
    testWidgets('group header $people online', (tester) async {
      final (fix, group) = await game(tester, onlinePeople: people);
      await fix.show(tester, ChatPage(roomId: group.id));
      await capture(tester, 'group_header_$people');
    });
    testWidgets('linked group header $people online', (tester) async {
      final (fix, group) = await game(tester, onlinePeople: people);
      final other = fix.addGroup('!xgrp:x', network: 'Xbox');
      fix.addMember(other, '@xbox_0187:x', 'SamPlays');
      other.summary.mJoinedMemberCount = 3;
      addFakeSpace(fix.client, '!sp-xb3:x', 'Xbox', [other.id]);
      final contacts =
          fix
                  .client
                  .accountData['im.fluffychat.merged_contacts']!
                  .content['contacts']!
              as Map;
      fix.linkAll({
        for (final id in contacts.keys)
          id as String: (contacts[id] as Map).cast(),
        'c_grp': {
          'rooms': [group.id, other.id],
          'send_via': group.id,
          'updated': 1,
        },
      });
      await fix.show(tester, ChatPage(roomId: group.id, contactId: 'c_grp'));
      await capture(tester, 'group_header_linked_$people');
    });
  }

  testWidgets('group details, member menu and sheet', (tester) async {
    final (fix, group) = await game(tester, onlinePeople: 2);
    await fix.show(tester, ChatDetails(roomId: group.id));
    tester.view.physicalSize = const Size(411 * 2, 1500 * 2);
    await fix.settle(tester);
    await capture(tester, 'group_details');
    await tester.tap(find.byType(ParticipantListItem).at(2));
    await fix.settle(tester);
    await capture(tester, 'group_member_menu');
    await tester.tap(find.text('Playing Halo Infinite on Xbox').last);
    await fix.settle(tester);
    await capture(tester, 'group_member_sheet');
  });

  testWidgets('group members page', (tester) async {
    final (fix, group) = await game(tester, onlinePeople: 2);
    fix.client.serverMembers[group.id] = [
      for (final (i, (id, name)) in [
        ('@me:x', 'Gray'),
        (OnlineStatusFixture.iMessageOf('0142'), 'Alex Example'),
        (OnlineStatusFixture.iMessageOf('0199'), 'Jo Example'),
        (OnlineStatusFixture.iMessageOf('0187'), 'Sam Example'),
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
    await fix.show(tester, ChatMembersPage(roomId: group.id));
    await capture(tester, 'group_members_page');
  });

  for (final on in [true, false]) {
    testWidgets('privacy settings ${on ? 'on' : 'off'}', (tester) async {
      tester.view.physicalSize = const Size(411 * 2, 800 * 2);
      tester.view.devicePixelRatio = 2;
      addTearDown(tester.view.reset);
      final client = (await tester.runAsync(
        () => setUpFakeSettings('privacy screenshot'),
      ))!;
      addTearDown(() => OnlineStatus.setEnabled(true));
      await OnlineStatus.setEnabled(on);
      await pumpFakeSettings(
        tester,
        client,
        fakeSettingsRouter('/rooms/settings/security'),
        builder: (context, child) => Theme(
          data: FluffyThemes.buildTheme(context, Brightness.dark),
          child: child!,
        ),
      );
      await capture(tester, 'privacy_${on ? 'on' : 'off'}');
      await finishFakeSettings(tester, client);
    });
  }

  /// A group with messages from Sam, online, Alex, away, and Jo, who has no
  /// status.
  Future<(OnlineStatusFixture, FakeChatListRoom)> conversation(
    WidgetTester tester,
  ) async {
    final (fix, group) = await game(tester, onlinePeople: 1);
    fix.setPresence(PresenceType.unavailable, user: '@xbox_0142:x');
    final room = group as FakeChatListRoom;
    room.timelineEvents = [
      for (final (i, (sender, body)) in [
        ('0187', "Yeah you haven't seen the TikToks"),
        ('0142', "I've hopped on"),
        ('0142', 'I sent an invite'),
        ('0199', 'Give me ten minutes'),
        ('', 'On my way'),
        ('0187', 'Bet'),
        ('0199', 'Almost there'),
        ('0142', 'brb'),
      ].indexed)
        Event(
          content: {'msgtype': 'm.text', 'body': body},
          type: EventTypes.Message,
          eventId: '\$c$i',
          senderId: sender.isEmpty
              ? '@me:x'
              : OnlineStatusFixture.iMessageOf(sender),
          originServerTs: DateTime(2026, 1, 1, 12, i),
          room: room,
        ),
    ];
    return (fix, room);
  }

  Future<void> hover(WidgetTester tester, Finder finder) async {
    final mouse = await tester.createGesture(kind: ui.PointerDeviceKind.mouse);
    await mouse.addPointer(location: Offset.zero);
    addTearDown(mouse.removePointer);
    await mouse.moveTo(tester.getCenter(finder));
  }

  testWidgets('group timeline', (tester) async {
    final (fix, group) = await conversation(tester);
    await fix.show(tester, ChatPage(roomId: group.id));
    await capture(tester, 'timeline');
    final chat = tester.state<ChatController>(find.byType(ChatPageWithRoom));
    chat.onSelectMessage(
      chat.timeline!.events.firstWhere((event) => event.body == 'Bet'),
    );
    await fix.settle(tester);
    await capture(tester, 'timeline_selected');
    chat.clearSelectedEvents();
    await fix.settle(tester);
    await hover(tester, find.byType(SenderOnlineStatus).at(2));
    await fix.settle(tester);
    await capture(tester, 'timeline_tooltip');
  });

  testWidgets('group timeline over a wallpaper', (tester) async {
    final (fix, group) = await conversation(tester);
    const wallpaper = 'mxc://x/wallpaper';
    await tester.runAsync(() async {
      final recorder = ui.PictureRecorder();
      final canvas = Canvas(recorder);
      for (var i = 0; i < 40; i++) {
        canvas.drawRect(
          Rect.fromLTWH(0, i * 20, 411, 20),
          Paint()
            ..color = i.isEven
                ? const Color(0xFFB0407A)
                : const Color(0xFF2E9C8F),
        );
      }
      final image = await recorder.endRecording().toImage(411, 800);
      final png = await image.toByteData(format: ui.ImageByteFormat.png);
      MxcImage.prime(
        cacheName: '',
        cacheKey: wallpaper,
        bytes: png!.buffer.asUint8List(),
      );
      fix.client.accountData[ApplicationAccountConfigExtension.accountDataKey] =
          BasicEvent(
            type: ApplicationAccountConfigExtension.accountDataKey,
            content: const ApplicationAccountConfig(
              wallpaperUrl: null,
              wallpaperOpacity: 1,
              wallpaperBlur: 0,
            ).toJson()..['wallpaper_url'] = wallpaper,
          );
    });
    await fix.show(tester, ChatPage(roomId: group.id));
    await fix.settle(tester);
    await capture(tester, 'timeline_wallpaper');
  });

  for (final (name, type, status, choice) in [
    ('online', online, null, null),
    ('playing', online, 'Halo Infinite', null),
    ('playing_long', online, 'The Elder Scrolls V: Skyrim Special', null),
    ('away', PresenceType.unavailable, null, null),
    ('offline', PresenceType.offline, null, null),
    ('hidden', online, null, 'hidden'),
  ]) {
    testWidgets('member menu $name', (tester) async {
      final (fix, group) = await conversation(tester);
      fix.setPresence(type, status: status, user: '@xbox_0187:x');
      if (choice != null) {
        final contacts =
            fix
                    .client
                    .accountData['im.fluffychat.merged_contacts']!
                    .content['contacts']!
                as Map;
        fix.linkAll({
          for (final id in contacts.keys)
            id as String: (contacts[id] as Map).cast(),
          'c_sam': {
            ...(contacts['c_sam'] as Map).cast<String, Object?>(),
            'online_status': choice,
          },
        });
      }
      await fix.show(tester, ChatPage(roomId: group.id));
      await tester.tap(
        find.descendant(
          of: find.byType(SenderOnlineStatus).at(2),
          matching: find.byType(Avatar),
        ),
      );
      await fix.settle(tester);
      await capture(tester, 'menu_$name');
    });
  }
}
