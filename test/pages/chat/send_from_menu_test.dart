// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

// ignore_for_file: depend_on_referenced_packages

import 'dart:async';
import 'dart:convert';

import 'package:fluffychat/pages/chat/chat.dart';
import 'package:fluffychat/utils/send_warning/imessage_handles_contract.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:matrix/matrix.dart';

import '../../widgets/online_status_harness.dart';
import '../chat_list/chat_list_fakes.dart';

const _phone = 'tel:+14045550112';
const _email = 'mailto:gray@example.com';
const _salGhost = '@imessage_tel=3a+15555550123:x';
const _shown = '(404) 555-0112';

/// The proxy's path for Sal's chat, its segments decoded.
const _path = [
  '_matrix',
  'client',
  'unstable',
  'net.graysons.bridge',
  'imessage',
  'v3',
  'send_handle',
  '!imsg:x',
];

/// The network menu's "Send from" row and its submenu, in Sal's iMessage
/// chat, against the bridge's contract v1 through a fake HTTP client.
void main() {
  late OnlineStatusFixture sal;
  final requests = <http.Request>[];

  /// What the bridge answers a GET, and a PUT, with; a completer holds the
  /// GET's answer back.
  late http.Response getAnswer;
  late http.Response putAnswer;
  Completer<void>? holdGet;

  final menuButton = find.byKey(const ValueKey('network-menu-button'));
  final row = find.byKey(const ValueKey('send-from-row'));
  final automatic = find.byKey(const ValueKey('send-from-automatic'));
  final emailRow = find.byKey(const ValueKey('send-from-$_email'));

  Map<String, Object?> v1({
    String? sendFrom = _phone,
    String reason = 'addressed',
    String? chosenBy,
    String? addressed = _phone,
    bool changeable = true,
    String service = 'iMessage',
    List<String> available = const [_phone, _email],
  }) => {
    'version': 1,
    'service': service,
    'send_from': sendFrom,
    'reason': reason,
    'chosen_by': chosenBy,
    'addressed': addressed,
    'their_address': 'tel:+15555550123',
    'available': available,
    'changeable': changeable,
  };

  void setHandles(Map<String, Object?> content) => sal.imessage.setState(
    StrippedStateEvent(
      type: handlesStateType,
      content: content,
      senderId: '@imessagebot:x',
      stateKey: handlesStateKey,
    ),
  );

  setUp(() async {
    sal = await OnlineStatusFixture.create(name: 'Sal');
    requests.clear();
    holdGet = null;
    getAnswer = http.Response(jsonEncode(v1()), 200);
    putAnswer = http.Response(jsonEncode(v1()), 200);
    sal.client
      ..homeserver = Uri.parse('https://x.example')
      ..accessToken = 'token'
      ..httpClient = MockClient((request) async {
        if (!request.url.path.contains('/v3/send_handle/')) {
          return http.Response(jsonEncode({'errcode': 'M_NOT_FOUND'}), 404);
        }
        requests.add(request);
        if (request.method == 'GET') {
          await holdGet?.future;
          return getAnswer;
        }
        return putAnswer;
      });
  });
  tearDown(() => tearDownFakeChatList(sal.client));

  Future<void> openMenu(WidgetTester tester) async {
    await sal.show(tester, const ChatPage(roomId: '!imsg:x'));
    await tester.tap(menuButton);
    await sal.settle(tester);
  }

  Future<void> tap(WidgetTester tester, Finder finder) async {
    await tester.tap(finder);
    await sal.settle(tester);
  }

  List<String> methods() => [for (final r in requests) r.method];

  testWidgets('shows the address and why, without asking the bridge', (
    tester,
  ) async {
    setHandles(v1());
    await openMenu(tester);
    expect(find.text('Send from $_shown'), findsOneWidget);
    expect(find.text('The number Sal wrote to'), findsOneWidget);
    expect(requests, isEmpty);
  });

  for (final (content, why) in [
    (
      v1(sendFrom: _email, reason: 'chosen', chosenBy: 'apple_device'),
      'Chosen on your iPhone or Mac',
    ),
    (
      v1(sendFrom: _email, reason: 'chosen', chosenBy: 'client'),
      'You chose this',
    ),
    (v1(reason: 'default', addressed: null), 'Your default address'),
    (v1(sendFrom: _email, addressed: _email), 'The address Sal wrote to'),
  ]) {
    testWidgets('says why: $why', (tester) async {
      setHandles(content);
      await openMenu(tester);
      expect(find.text(why), findsOneWidget);
    });
  }

  testWidgets('on a phone the submenu takes the menu\'s place; picking the '
      'email PUTs it', (tester) async {
    setHandles(v1());
    await openMenu(tester);
    await tap(tester, row);
    expect(find.text('Add network'), findsNothing);
    expect(find.text('Automatic'), findsOneWidget);
    expect(find.text('The address Sal writes to'), findsOneWidget);
    expect(find.text('Sal wrote to this'), findsOneWidget);
    expect(
      find.descendant(of: automatic, matching: find.byIcon(Icons.check)),
      findsOneWidget,
    );
    await tap(tester, emailRow);
    expect(methods(), ['PUT']);
    expect(requests.single.url.pathSegments, _path);
    expect(requests.single.headers['Authorization'], 'Bearer token');
    expect(jsonDecode(requests.single.body), {'send_from': _email});
    expect(find.text('Automatic'), findsNothing);
  });

  testWidgets('Automatic clears a chosen address; picking the current choice '
      'asks nothing', (tester) async {
    setHandles(v1(sendFrom: _email, reason: 'chosen', chosenBy: 'client'));
    await openMenu(tester);
    await tap(tester, row);
    expect(
      find.descendant(of: emailRow, matching: find.byIcon(Icons.check)),
      findsOneWidget,
    );
    await tap(tester, emailRow);
    expect(requests, isEmpty);
    await tester.tap(menuButton);
    await sal.settle(tester);
    await tap(tester, row);
    await tap(tester, automatic);
    expect(methods(), ['PUT']);
    expect(jsonDecode(requests.single.body), {'send_from': null});
  });

  testWidgets('the back row opens the network menu again', (tester) async {
    setHandles(v1());
    await openMenu(tester);
    await tap(tester, row);
    await tap(tester, find.text('Send from'));
    expect(find.text('Add network'), findsOneWidget);
    expect(find.text('Send from $_shown'), findsOneWidget);
  });

  testWidgets('with a mouse the submenu cascades beside the menu, and a pick '
      'closes both', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    setHandles(v1());
    await sal.show(tester, const ChatPage(roomId: '!imsg:x'));
    // A desktop window.
    tester.view.physicalSize = const Size(1100 * 2, 800 * 2);
    await sal.settle(tester);
    await tap(tester, menuButton);
    await tap(tester, row);
    expect(find.text('Add network'), findsOneWidget);
    expect(find.text('Automatic'), findsOneWidget);
    final menuRow = tester.getRect(row);
    final submenu = tester.getRect(automatic);
    // Beside the row, not over it: to its left, or its right when the left
    // has no room.
    expect(
      submenu.right <= menuRow.left || submenu.left >= menuRow.right,
      isTrue,
      reason: 'submenu $submenu, row $menuRow',
    );
    expect(submenu.top, moreOrLessEquals(menuRow.top, epsilon: 1));
    await tap(tester, emailRow);
    expect(jsonDecode(requests.single.body), {'send_from': _email});
    expect(find.text('Add network'), findsNothing);
    expect(find.text('Automatic'), findsNothing);
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('with a mouse in a window too narrow to cascade, the submenu '
      'takes the menu\'s place', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    setHandles(v1());
    await openMenu(tester);
    await tap(tester, row);
    expect(find.text('Add network'), findsNothing);
    expect(find.text('Automatic'), findsOneWidget);
    await tap(tester, emailRow);
    expect(jsonDecode(requests.single.body), {'send_from': _email});
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('with no state event it asks the bridge as the menu opens, '
      'saying Not known yet until it answers', (tester) async {
    holdGet = Completer();
    await openMenu(tester);
    expect(methods(), ['GET']);
    expect(requests.single.url.pathSegments, _path);
    expect(find.text('Not known yet'), findsOneWidget);
    holdGet!.complete();
    await sal.settle(tester);
    expect(find.text('Send from $_shown'), findsOneWidget);
    // The answer stands: opening again asks nothing.
    await tester.tapAt(Offset.zero);
    await sal.settle(tester);
    await tester.tap(menuButton);
    await sal.settle(tester);
    expect(methods(), ['GET']);
  });

  testWidgets('a bridge that is not connected leaves it Not known yet and '
      'closed', (tester) async {
    getAnswer = http.Response(
      jsonEncode({'errcode': 'NET.GRAYSONS.IMESSAGE.NOT_CONNECTED'}),
      503,
    );
    await openMenu(tester);
    expect(find.text('Not known yet'), findsOneWidget);
    await tap(tester, row);
    expect(find.text('Automatic'), findsNothing);
  });

  testWidgets('an SMS chat shows its address, disabled', (tester) async {
    setHandles(
      v1(
        sendFrom: _email,
        reason: 'sms',
        addressed: null,
        changeable: false,
        service: 'SMS',
        available: const [_email],
      ),
    );
    await openMenu(tester);
    expect(find.text('Send from gray@example.com'), findsOneWidget);
    expect(find.text("SMS chats can't change this"), findsOneWidget);
    expect(
      find.descendant(of: row, matching: find.byIcon(Icons.chevron_right)),
      findsNothing,
    );
    await tap(tester, row);
    expect(find.text('Automatic'), findsNothing);
    expect(requests, isEmpty);
  });

  testWidgets('a 409 says why, asks again, and the row turns disabled', (
    tester,
  ) async {
    setHandles(v1());
    putAnswer = http.Response(
      jsonEncode({'errcode': 'NET.GRAYSONS.IMESSAGE.NOT_CHANGEABLE'}),
      409,
    );
    getAnswer = http.Response(jsonEncode(v1(changeable: false)), 200);
    await openMenu(tester);
    await tap(tester, row);
    await tap(tester, emailRow);
    expect(methods(), ['PUT', 'GET']);
    expect(
      find.text(
        "Couldn't change the address: this chat can't change its address",
      ),
      findsOneWidget,
    );
    await tester.tap(menuButton);
    await sal.settle(tester);
    expect(find.text("This chat can't change this"), findsOneWidget);
    await tap(tester, row);
    expect(find.text('Automatic'), findsNothing);
  });

  testWidgets('a group has no Send from row and asks nothing', (tester) async {
    final group = addFakeChat(sal.client, '!grp:x', 'Game night');
    addFakeBridge(group);
    group.setMessages(const ['who is hosting?'], partner: _salGhost);
    addFakeSpace(sal.client, '!sp-grp:x', 'iMessage', ['!grp:x']);
    await sal.show(tester, const ChatPage(roomId: '!grp:x'));
    await tap(tester, menuButton);
    expect(find.text('Add network'), findsOneWidget);
    expect(row, findsNothing);
    expect(requests, isEmpty);
  });
}
