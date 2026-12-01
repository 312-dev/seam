// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

// ignore_for_file: depend_on_referenced_packages

import 'package:fluffychat/pages/chat/chat.dart';
import 'package:fluffychat/utils/merged_contacts/phone_number.dart';
import 'package:fluffychat/utils/merged_contacts/store.dart';
import 'package:fluffychat/widgets/avatar.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:matrix/matrix.dart';

import '../pages/chat_list/chat_list_fakes.dart';
import 'online_status_harness.dart';

/// The network button in a chat's app bar: only the network the next
/// message goes out on, with a menu of the chat's networks behind it.
void main() {
  late OnlineStatusFixture sam;
  final haptics = <Object?>[];

  setUp(() async {
    sam = await OnlineStatusFixture.create();
    haptics.clear();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, (call) async {
          if (call.method == 'HapticFeedback.vibrate') {
            haptics.add(call.arguments);
          }
          return null;
        });
  });
  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, null);
    tearDownFakeChatList(sam.client);
  });

  final button = find.byKey(const ValueKey('network-menu-button'));
  Finder row(String roomId) => find.byKey(ValueKey('network-$roomId'));
  final addNetwork = find.text('Add network');
  final phone = formatPhoneForDisplay('+15555550123');

  ChatController chat(WidgetTester tester) =>
      tester.state<ChatController>(find.byType(ChatPageWithRoom));

  Future<void> openMerged(WidgetTester tester) =>
      sam.show(tester, const ChatPage(roomId: '!imsg:x', contactId: 'c_1'));

  Future<void> openMenu(WidgetTester tester) async {
    await tester.tap(button);
    await sam.settle(tester);
  }

  /// Waits out a change of network, and the wait before looking for merge
  /// suggestions after the contact changes.
  Future<void> settlePick(WidgetTester tester) async {
    await sam.settle(tester);
    await tester.pump(const Duration(seconds: 4));
  }

  const tick = 'HapticFeedbackType.selectionClick';

  /// The names on the logos the button shows.
  List<String?> logos(WidgetTester tester) => [
    for (final avatar in tester.widgetList<Avatar>(
      find.descendant(of: button, matching: find.byType(Avatar)),
    ))
      avatar.name,
  ];

  Finder inRow(String roomId, Finder matching) =>
      find.descendant(of: row(roomId), matching: matching);

  /// Adds Sam on WhatsApp, in a WhatsApp space, as a third network.
  void addWhatsApp() {
    sam.addChat(
      '!wa:x',
      'Sam Example',
      '@whatsapp_tel=3a+15555550123:x',
      'WhatsApp',
    );
    addFakeSpace(sam.client, '!sp-wa:x', 'WhatsApp', ['!wa:x']);
  }

  testWidgets('collapsed, it shows only the network the next message takes', (
    tester,
  ) async {
    sam.link();
    await openMerged(tester);
    expect(button, findsOneWidget);
    expect(logos(tester), ['iMessage']);
    expect(
      find.descendant(of: button, matching: find.byIcon(Icons.expand_more)),
      findsOneWidget,
    );
    expect(row('!xbox:x'), findsNothing);
    expect(addNetwork, findsNothing);
    expect(find.byTooltip('Same person on other networks'), findsNothing);
  });

  testWidgets('its menu lists each network with its address and the check', (
    tester,
  ) async {
    sam.link();
    await openMerged(tester);
    await openMenu(tester);
    expect(inRow('!imsg:x', find.text('iMessage')), findsOneWidget);
    // The default network says so after its address.
    expect(inRow('!imsg:x', find.text('$phone · Default')), findsOneWidget);
    expect(inRow('!imsg:x', find.byIcon(Icons.check)), findsOneWidget);
    expect(inRow('!xbox:x', find.text('Xbox')), findsOneWidget);
    // Xbox's user ID carries no number: the person's name there.
    expect(inRow('!xbox:x', find.text('Sam Example')), findsOneWidget);
    expect(inRow('!xbox:x', find.byIcon(Icons.check)), findsNothing);
    expect(addNetwork, findsOneWidget);
    final top = tester.getTopLeft(row('!imsg:x')).dy;
    final next = tester.getTopLeft(row('!xbox:x')).dy;
    expect(top, lessThan(next));
    expect(next, lessThan(tester.getTopLeft(addNetwork).dy));
  });

  testWidgets('picking a network switches to it, as the buttons did', (
    tester,
  ) async {
    sam.link();
    await openMerged(tester);
    await openMenu(tester);
    await tester.tap(row('!xbox:x'));
    await settlePick(tester);
    expect(chat(tester).composerTarget.roomId, '!xbox:x');
    // Picked as the default too, as tapping a network button did.
    expect(
      MergedContactsStore.forClient(
        sam.client,
      ).contactForRoom('!imsg:x')?.sendVia,
      '!xbox:x',
    );
    expect(addNetwork, findsNothing);
    expect(logos(tester), ['Xbox']);
  });

  testWidgets('Add network opens the sheet the dashed plus opened', (
    tester,
  ) async {
    sam.link();
    await openMerged(tester);
    await openMenu(tester);
    await tester.tap(addNetwork);
    await sam.settle(tester);
    expect(find.text('Add a chat to Sam Example'), findsOneWidget);
  });

  testWidgets('a long press flips straight to the other of two networks', (
    tester,
  ) async {
    sam.link();
    await openMerged(tester);
    final semantics = tester.ensureSemantics();
    expect(
      tester.getSemantics(button),
      isSemantics(onLongPressHint: 'Switch to Xbox'),
    );
    expect(find.byTooltip('iMessage\nHold to switch to Xbox'), findsOneWidget);
    semantics.dispose();

    await tester.longPress(button);
    await settlePick(tester);
    expect(chat(tester).composerTarget.roomId, '!xbox:x');
    expect(logos(tester), ['Xbox']);
    expect(addNetwork, findsNothing);
    // The selection tick alone, not the platform's long-press buzz too.
    expect(haptics, [tick]);

    await tester.longPress(button);
    await settlePick(tester);
    expect(chat(tester).composerTarget.roomId, '!imsg:x');
  });

  testWidgets('with three networks a long press opens the menu', (
    tester,
  ) async {
    addWhatsApp();
    sam.link(rooms: ['!imsg:x', '!xbox:x', '!wa:x']);
    await openMerged(tester);
    expect(find.byTooltip('iMessage'), findsOneWidget);
    await tester.longPress(button);
    await sam.settle(tester);
    expect(addNetwork, findsOneWidget);
    expect(row('!wa:x'), findsOneWidget);
    expect(chat(tester).composerTarget.roomId, '!imsg:x');
    expect(haptics, isNot(contains(tick)));
  });

  testWidgets('while replying the other networks show but cannot be picked', (
    tester,
  ) async {
    sam.link();
    await openMerged(tester);
    chat(tester).replyAction(
      replyTo: Event(
        content: {'msgtype': 'm.text', 'body': 'gg'},
        type: EventTypes.Message,
        eventId: r'$gg',
        senderId: OnlineStatusFixture.ghost,
        originServerTs: DateTime(2026),
        room: sam.xbox,
      ),
    );
    await sam.settle(tester);
    expect(logos(tester), ['Xbox']);

    // A long press does not flip a fixed network; it opens the menu.
    await tester.longPress(button);
    await sam.settle(tester);
    expect(haptics, isNot(contains(tick)));
    expect(
      find.text("Replies and edits keep their message's network"),
      findsOneWidget,
    );
    expect(
      tester.widget<PopupMenuItem<String>>(row('!imsg:x')).enabled,
      isFalse,
    );
    expect(
      tester.widget<PopupMenuItem<String>>(row('!xbox:x')).enabled,
      isTrue,
    );
    await tester.tap(row('!imsg:x'), warnIfMissed: false);
    await sam.settle(tester);
    expect(chat(tester).composerTarget.roomId, '!xbox:x');
  });

  testWidgets('a chat on one network shows it, and Add network', (
    tester,
  ) async {
    await sam.show(tester, const ChatPage(roomId: '!xbox:x'));
    expect(logos(tester), ['Xbox']);
    expect(find.byTooltip('Xbox'), findsOneWidget);
    await tester.longPress(button);
    await sam.settle(tester);
    expect(row('!xbox:x'), findsOneWidget);
    expect(inRow('!xbox:x', find.byIcon(Icons.check)), findsOneWidget);
    // A lone network is not called the default.
    expect(inRow('!xbox:x', find.text('Sam Example')), findsOneWidget);
    expect(addNetwork, findsOneWidget);
    expect(haptics, isNot(contains(tick)));
  });

  testWidgets('a bridged group shows how many people it has', (tester) async {
    final group = sam.addGroup('!grp:x');
    sam.addMember(group, '@imessage_tel=3a+15555550144:x', 'Drew');
    sam.addMember(group, '@imessage_tel=3a+15555550155:x', 'Harrison');
    addFakeSpace(sam.client, '!sp-grp:x', 'iMessage', ['!grp:x']);
    await sam.show(tester, const ChatPage(roomId: '!grp:x'));
    await openMenu(tester);
    // The user, Drew and Harrison; not the bridge's bot.
    expect(inRow('!grp:x', find.text('3 participants')), findsOneWidget);
  });
}
