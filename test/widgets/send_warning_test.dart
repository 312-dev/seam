// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

// ignore_for_file: depend_on_referenced_packages

import 'dart:convert';

import 'package:fluffychat/config/setting_keys.dart';
import 'package:fluffychat/pages/chat/chat.dart';
import 'package:fluffychat/utils/merged_contacts/store.dart';
import 'package:fluffychat/utils/send_warning/imessage_handles_contract.dart';
import 'package:fluffychat/widgets/avatar.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:matrix/matrix.dart';

import '../pages/chat_list/chat_list_fakes.dart';
import 'online_status_harness.dart';

const _salOnImessage = '@imessage_tel=3a+15555550123:x';
const _salOnGm = '@gmessages_sal:x';
const _phone = 'tel:+14045550112';
const _email = 'mailto:gray@example.com';

/// The user's phone number as the warning shows it: in full, as the app
/// formats numbers, kept on one line.
const _shown = '(404)\u00A0555-0112';

/// The warnings before a message leaves on another network, or from another
/// address, than the one the other person last reached the user on.
void main() {
  late OnlineStatusFixture sal;
  late FakeChatListRoom imessage;
  late FakeChatListRoom gmessages;

  final dialog = find.byType(AlertDialog);
  final networkWarning = find.byKey(const ValueKey('send-warning-network'));
  final addressWarning = find.byKey(const ValueKey('send-warning-address'));
  final sendAsIs = find.byKey(const ValueKey('send-warning-as-is'));
  final cancel = find.byKey(const ValueKey('send-warning-cancel'));
  final sendThere = find.byKey(const ValueKey('send-warning-switch'));
  final dontAsk = find.byKey(const ValueKey('send-warning-dont-ask'));
  final input = find.byKey(const Key('chat_input_field'));
  final sendButton = find.byKey(const Key('send_button'));

  setUp(() async {
    sal = await OnlineStatusFixture.create(name: 'Sal');
    imessage = sal.imessage;
    // Sal's newest message is on iMessage.
    imessage.setMessages(const ['Yes! Where?'], partner: _salOnImessage);
    gmessages = addFakeChat(sal.client, '!gm:x', 'Sal', partner: _salOnGm);
    addFakeBridge(
      gmessages,
      bot: '@gmessagesbot:x',
      network: 'Google Messages',
    );
    addFakeSpace(sal.client, '!sp-gm:x', 'Google Messages', ['!gm:x']);
    // On Google Messages the user wrote last, after something of Sal's
    // from earlier.
    gmessages.setMessages(
      const ['earlier', 'Want to grab lunch Friday?'],
      partner: _salOnGm,
      end: DateTime(2026).subtract(const Duration(hours: 2)),
    );
    imessage.recordTexts = true;
    gmessages.recordTexts = true;
    await AppSettings.sendTypingNotifications.setItem(false);
    await AppSettings.store.remove(AppSettings.warnBeforeSendingElsewhere.key);
    await AppSettings.store.remove(AppSettings.sendWarningChoices.key);
  });
  tearDown(() => tearDownFakeChatList(sal.client));

  /// Links Sal's iMessage and Google Messages chats, the next message going
  /// out on [sendVia].
  void link({String sendVia = '!gm:x'}) => sal.linkAll({
    'c_1': {
      'rooms': ['!imsg:x', '!gm:x'],
      'send_via': sendVia,
      'updated': 1,
    },
  });

  Future<void> openMerged(WidgetTester tester) =>
      sal.show(tester, const ChatPage(roomId: '!imsg:x', contactId: 'c_1'));

  ChatController chat(WidgetTester tester) =>
      tester.state<ChatController>(find.byType(ChatPageWithRoom));

  Future<void> send(WidgetTester tester, String text) async {
    await tester.enterText(input, text);
    await tester.pump();
    await tester.tap(sendButton);
    await sal.settle(tester);
    // Past the composer's rate-limited rebuild, so no timer outlives a test.
    await tester.pump(const Duration(seconds: 1));
  }

  Future<void> tap(WidgetTester tester, Finder finder) async {
    await tester.tap(finder);
    await sal.settle(tester);
  }

  String composerText(WidgetTester tester) => chat(tester).sendController.text;

  List<String> sentOn(FakeChatListRoom room) => [
    for (final sent in room.sentTexts) sent.text,
  ];

  /// Sal writes again on [room], newer than anything before.
  void salWrites(FakeChatListRoom room, String body, {int hours = 6}) {
    room.lastEvent = Event(
      content: {'msgtype': 'm.text', 'body': body},
      type: EventTypes.Message,
      eventId: '\$${room.id}-$body',
      senderId: room == imessage ? _salOnImessage : _salOnGm,
      originServerTs: DateTime(2026).add(Duration(hours: hours)),
      room: room,
    );
  }

  group('network', () {
    testWidgets('a network Seam picked asks first, naming both networks', (
      tester,
    ) async {
      link();
      await openMerged(tester);
      final semantics = tester.ensureSemantics();
      await send(tester, 'How about Revival Food Hall');
      expect(networkWarning, findsOneWidget);
      // Plain text naming the networks in words, read out as shown.
      for (final text in [
        'Send with Google Messages?',
        "Sal's last message came from iMessage.",
        'Send with iMessage',
        'Send with Google Messages',
        'Cancel',
        "Don't ask again",
      ]) {
        expect(find.text(text), findsOneWidget);
        expect(find.bySemanticsLabel(text), findsWidgets);
      }
      expect(
        find.descendant(of: dialog, matching: find.byType(Avatar)),
        findsNothing,
      );
      // Stacked on a phone: the filled button on top, Cancel last.
      final tops = [
        for (final button in [sendThere, sendAsIs, cancel])
          tester.getTopLeft(button).dy,
      ];
      expect(tops[0], lessThan(tops[1]));
      expect(tops[1], lessThan(tops[2]));
      expect(sentOn(gmessages), isEmpty);
      expect(sentOn(imessage), isEmpty);
      semantics.dispose();
    });

    testWidgets('Send with Google Messages sends there, and nothing asks '
        'again until Sal '
        'writes', (tester) async {
      link();
      await openMerged(tester);
      await send(tester, 'How about Revival Food Hall');
      await tap(tester, sendAsIs);
      expect(dialog, findsNothing);
      expect(sentOn(gmessages), ['How about Revival Food Hall']);

      await send(tester, 'Noon?');
      expect(dialog, findsNothing);
      expect(sentOn(gmessages), ['How about Revival Food Hall', 'Noon?']);

      salWrites(imessage, 'Sure!');
      await send(tester, 'See you there');
      expect(networkWarning, findsOneWidget);
      expect(sentOn(gmessages), hasLength(2));
    });

    testWidgets('a network picked in the network button is on purpose until '
        'Sal writes', (tester) async {
      link(sendVia: '!imsg:x');
      await openMerged(tester);
      // Two networks: a long press flips to the other.
      await tester.longPress(find.byKey(const ValueKey('network-menu-button')));
      await sal.settle(tester);
      await tester.pump(const Duration(seconds: 4));
      expect(chat(tester).composerTarget.roomId, '!gm:x');

      await send(tester, 'Texting from my other line');
      expect(dialog, findsNothing);
      expect(sentOn(gmessages), ['Texting from my other line']);

      // Later, with nothing new from Sal, still quiet.
      await send(tester, 'Running late, 12:15 ok?');
      expect(dialog, findsNothing);

      salWrites(imessage, 'Sure!');
      await send(tester, 'Great');
      expect(networkWarning, findsOneWidget);
    });

    testWidgets('not when the message goes out where Sal wrote', (
      tester,
    ) async {
      link(sendVia: '!imsg:x');
      await openMerged(tester);
      await send(tester, 'How about Revival Food Hall');
      expect(dialog, findsNothing);
      expect(sentOn(imessage), ['How about Revival Food Hall']);
    });

    testWidgets('Send with iMessage switches to it and sends there', (
      tester,
    ) async {
      link();
      await openMerged(tester);
      await send(tester, 'How about Revival Food Hall');
      await tap(tester, sendThere);
      await tester.pump(const Duration(seconds: 4));
      expect(sentOn(imessage), ['How about Revival Food Hall']);
      expect(sentOn(gmessages), isEmpty);
      expect(chat(tester).composerTarget.roomId, '!imsg:x');
      expect(
        MergedContactsStore.forClient(
          sal.client,
        ).contactForRoom('!imsg:x')?.sendVia,
        '!imsg:x',
      );
      await send(tester, 'Noon?');
      expect(dialog, findsNothing);
      expect(sentOn(imessage), hasLength(2));
    });

    testWidgets('Cancel or dismissing sends nothing and keeps the draft', (
      tester,
    ) async {
      link();
      await openMerged(tester);
      await send(tester, 'How about Revival Food Hall');
      expect(networkWarning, findsOneWidget);
      await tap(tester, cancel);
      expect(dialog, findsNothing);
      expect(composerText(tester), 'How about Revival Food Hall');

      await tester.tap(sendButton);
      await sal.settle(tester);
      expect(networkWarning, findsOneWidget);
      // A tap on the scrim.
      await tester.tapAt(const Offset(4, 4));
      await sal.settle(tester);
      expect(dialog, findsNothing);
      expect(composerText(tester), 'How about Revival Food Hall');

      await tester.tap(sendButton);
      await sal.settle(tester);
      expect(networkWarning, findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await sal.settle(tester);
      expect(dialog, findsNothing);
      expect(composerText(tester), 'How about Revival Food Hall');
      expect(sentOn(gmessages), isEmpty);
      expect(sentOn(imessage), isEmpty);
      expect(AppSettings.warnBeforeSendingElsewhere.value, isTrue);
    });

    testWidgets("Don't ask again turns the setting off, whichever "
        'button is pressed', (tester) async {
      link();
      await openMerged(tester);
      await send(tester, 'How about Revival Food Hall');
      await tap(tester, dontAsk);
      await tap(tester, sendAsIs);
      expect(AppSettings.warnBeforeSendingElsewhere.value, isFalse);
      expect(sentOn(gmessages), ['How about Revival Food Hall']);

      await AppSettings.warnBeforeSendingElsewhere.setItem(true);
      salWrites(imessage, 'Sure!');
      await send(tester, 'Noon?');
      await tap(tester, dontAsk);
      await tap(tester, sendThere);
      expect(AppSettings.warnBeforeSendingElsewhere.value, isFalse);
      expect(sentOn(imessage), ['Noon?']);
    });

    testWidgets('with the setting off, nothing asks', (tester) async {
      await AppSettings.warnBeforeSendingElsewhere.setItem(false);
      link();
      await openMerged(tester);
      await send(tester, 'How about Revival Food Hall');
      expect(dialog, findsNothing);
      expect(sentOn(gmessages), ['How about Revival Food Hall']);
    });

    testWidgets('never in a group', (tester) async {
      final im = sal.addGroup('!g-im:x', name: 'Lunch crew');
      final gm = sal.addGroup(
        '!g-gm:x',
        network: 'Google Messages',
        name: 'Lunch crew',
      );
      addFakeSpace(sal.client, '!sp-gm2:x', 'Google Messages', ['!g-gm:x']);
      sal.addMember(im, _salOnImessage, 'Sal');
      im.setMessages(const ['Lunch?'], partner: _salOnImessage);
      gm.setMessages(
        const ['earlier', 'later'],
        partner: '@gmessages_pat:x',
        end: DateTime(2026).subtract(const Duration(hours: 2)),
      );
      gm.recordTexts = true;
      sal.linkAll({
        'c_g': {
          'rooms': ['!g-im:x', '!g-gm:x'],
          'send_via': '!g-gm:x',
          'updated': 1,
        },
      });
      await sal.show(
        tester,
        const ChatPage(roomId: '!g-im:x', contactId: 'c_g'),
      );
      await send(tester, 'Noon?');
      expect(dialog, findsNothing);
      expect(sentOn(gm), ['Noon?']);
    });

    testWidgets('never in a plain Matrix chat', (tester) async {
      final pat = addFakeChat(
        sal.client,
        '!pat:x',
        'Pat',
        partner: '@pat:matrix.org',
      );
      pat.setMessages(const ['hi'], partner: '@pat:matrix.org');
      pat.recordTexts = true;
      await sal.show(tester, const ChatPage(roomId: '!pat:x'));
      await send(tester, 'hey');
      expect(dialog, findsNothing);
      expect(sentOn(pat), ['hey']);
    });
  });

  group('address', () {
    final requests = <http.Request>[];
    late http.Response answer;

    setUp(() {
      requests.clear();
      answer = http.Response(
        jsonEncode({
          'addressed_handle': _phone,
          'send_handle': _phone,
          'send_handle_source': 'chosen',
          'chosen_by': 'client',
        }),
        200,
      );
      sal.client
        ..homeserver = Uri.parse('https://x.example')
        ..accessToken = 'token'
        ..httpClient = MockClient((request) async {
          if (request.url.path.endsWith('/send_handle')) {
            requests.add(request);
            return answer;
          }
          return http.Response(jsonEncode({'errcode': 'M_NOT_FOUND'}), 404);
        });
    });

    /// What the iMessage bridge says of Sal's chat: Sal wrote to the
    /// user's phone number, and the reply would come from their email.
    void setHandles({
      String? addressed = _phone,
      String? send = _email,
      String source = 'default',
      String? chosenBy,
      String sender = '@imessagebot:x',
    }) => imessage.setState(
      StrippedStateEvent(
        type: handlesStateType,
        content: {
          'addressed_handle': addressed,
          'their_handle': 'mailto:sal@example.com',
          'send_handle': send,
          'send_handle_source': source,
          'chosen_by': chosenBy,
          'available_handles': [_phone, _email],
          'sms': false,
        },
        senderId: sender,
        stateKey: handlesStateKey,
      ),
    );

    Future<void> openSal(WidgetTester tester) =>
        sal.show(tester, const ChatPage(roomId: '!imsg:x'));

    testWidgets('a reply from another address asks, naming both', (
      tester,
    ) async {
      setHandles();
      await openSal(tester);
      final semantics = tester.ensureSemantics();
      await send(tester, 'No worries');
      expect(addressWarning, findsOneWidget);
      const body =
          'Sal messaged you at $_shown, but this reply would come from '
          'gray@example.com.';
      for (final text in [
        'Different address',
        body,
        'Use $_shown',
        'Use gray@example.com',
        'Cancel',
      ]) {
        expect(find.text(text), findsOneWidget);
        expect(find.bySemanticsLabel(text), findsWidgets);
      }
      expect(
        find.descendant(of: dialog, matching: find.byType(Avatar)),
        findsNothing,
      );
      expect(sentOn(imessage), isEmpty);
      semantics.dispose();
    });

    testWidgets('Use (404) 555-0112 switches through the bridge, then '
        'sends', (tester) async {
      setHandles();
      await openSal(tester);
      await send(tester, 'No worries');
      await tap(tester, sendThere);
      expect(requests, hasLength(1));
      expect(requests.single.method, 'PUT');
      expect(requests.single.url.queryParameters['room_id'], '!imsg:x');
      expect(jsonDecode(requests.single.body), {'handle': _phone});
      expect(sentOn(imessage), ['No worries']);
      // The bridge's answer stands until its changed state syncs.
      await send(tester, 'See you soon');
      expect(dialog, findsNothing);
      setHandles(send: _phone, source: 'chosen', chosenBy: 'client');
      await send(tester, 'Thanks');
      expect(dialog, findsNothing);
      expect(sentOn(imessage), ['No worries', 'See you soon', 'Thanks']);
      expect(requests, hasLength(1));
    });

    for (final (status, reason) in [
      (400, "the bridge can't send from that address here"),
      (404, "the bridge doesn't know this chat"),
    ]) {
      testWidgets('a $status says why, sends nothing and keeps the draft', (
        tester,
      ) async {
        answer = http.Response(jsonEncode({'errcode': 'M_UNKNOWN'}), status);
        setHandles();
        await openSal(tester);
        await send(tester, 'No worries');
        await tap(tester, sendThere);
        expect(requests, hasLength(1));
        expect(
          find.text("Couldn't send from $_shown: $reason. Nothing was sent."),
          findsOneWidget,
        );
        expect(sentOn(imessage), isEmpty);
        expect(composerText(tester), 'No worries');
      });
    }

    testWidgets('an unknown address never asks', (tester) async {
      await openSal(tester);
      await send(tester, 'one');
      expect(dialog, findsNothing);
      setHandles(addressed: null);
      await send(tester, 'two');
      expect(dialog, findsNothing);
      setHandles(send: null);
      await send(tester, 'three');
      expect(dialog, findsNothing);
      // Nor state from anyone but the bridge bot.
      setHandles(sender: _salOnImessage);
      await send(tester, 'four');
      expect(dialog, findsNothing);
      expect(sentOn(imessage), ['one', 'two', 'three', 'four']);
    });

    testWidgets('an address a client chose never asks; one chosen on an '
        'Apple device does', (tester) async {
      setHandles(source: 'chosen', chosenBy: 'client');
      await openSal(tester);
      await send(tester, 'one');
      expect(dialog, findsNothing);
      setHandles(source: 'chosen', chosenBy: 'apple_device');
      await send(tester, 'two');
      expect(addressWarning, findsOneWidget);
    });

    testWidgets('Use gray@example.com holds until Sal writes in the chat '
        'again', (tester) async {
      setHandles();
      await openSal(tester);
      await send(tester, 'one');
      await tap(tester, sendAsIs);
      expect(sentOn(imessage), ['one']);
      expect(requests, isEmpty);
      await send(tester, 'two');
      expect(dialog, findsNothing);
      salWrites(imessage, 'Running 10 min late');
      await send(tester, 'three');
      expect(addressWarning, findsOneWidget);
    });

    testWidgets('in a merged chat, asked after the network', (tester) async {
      setHandles();
      link();
      await openMerged(tester);
      await send(tester, 'No worries');
      expect(networkWarning, findsOneWidget);
      await tap(tester, sendThere);
      expect(addressWarning, findsOneWidget);
      await tap(tester, sendAsIs);
      expect(sentOn(imessage), ['No worries']);
    });
  });
}
