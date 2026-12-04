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

/// The "From" line in the selected iMessage row of the network menu, its
/// Edit button and the dropdown of addresses it opens, in Sal's iMessage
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
  final line = find.byKey(const ValueKey('send-from-line'));
  final edit = find.byKey(const ValueKey('send-from-edit'));
  final automatic = find.byKey(const ValueKey('send-from-automatic'));
  final emailItem = find.byKey(const ValueKey('send-from-$_email'));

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

  Future<void> tap(WidgetTester tester, Finder finder) async {
    await tester.tap(finder);
    await sal.settle(tester);
  }

  Future<void> openMenu(WidgetTester tester) async {
    await sal.show(tester, const ChatPage(roomId: '!imsg:x'));
    await tap(tester, menuButton);
  }

  List<String> methods() => [for (final r in requests) r.method];

  /// Whether a semantics node's label says [text], as the "From" line's
  /// does with why.
  Finder spoken(String text) =>
      find.bySemanticsLabel(RegExp(RegExp.escape(text)));

  testWidgets('the selected iMessage row says where replies come from, with '
      'Edit, without asking the bridge', (tester) async {
    setHandles(v1());
    final semantics = tester.ensureSemantics();
    await openMenu(tester);
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('network-!imsg:x')),
        matching: find.text('From $_shown'),
      ),
      findsOneWidget,
    );
    expect(edit, findsOneWidget);
    expect(find.text('Edit'), findsOneWidget);
    // No row of its own.
    expect(find.byKey(const ValueKey('send-from-row')), findsNothing);
    expect(spoken('From $_shown. The number Sal wrote to'), findsOneWidget);
    expect(find.byTooltip('The number Sal wrote to'), findsOneWidget);
    expect(requests, isEmpty);
    semantics.dispose();
  });

  testWidgets('only under the selected network', (tester) async {
    setHandles(v1());
    sal.link(sendVia: '!xbox:x');
    await sal.show(tester, const ChatPage(roomId: '!imsg:x', contactId: 'c_1'));
    await tap(tester, menuButton);
    expect(find.byKey(const ValueKey('network-!xbox:x')), findsOneWidget);
    expect(line, findsNothing);
    // The row itself still picks the network.
    await tap(tester, find.byKey(const ValueKey('network-!imsg:x')));
    await tap(tester, menuButton);
    expect(line, findsOneWidget);
    // Past the merge suggestions the switch scheduled.
    await tester.pump(const Duration(seconds: 4));
  });

  testWidgets('Edit opens a dropdown under it; picking the email PUTs it, '
      'updates the line and keeps the network menu open', (tester) async {
    setHandles(v1());
    putAnswer = http.Response(
      jsonEncode(v1(sendFrom: _email, reason: 'chosen', chosenBy: 'client')),
      200,
    );
    await openMenu(tester);
    await tap(tester, edit);
    expect(automatic, findsOneWidget);
    expect(find.text('The address Sal writes to'), findsOneWidget);
    expect(find.text('Sal wrote to this'), findsOneWidget);
    expect(
      find.descendant(of: automatic, matching: find.byIcon(Icons.check)),
      findsOneWidget,
    );
    expect(
      tester.getRect(automatic).top,
      greaterThanOrEqualTo(tester.getRect(edit).bottom),
    );
    await tap(tester, emailItem);
    expect(methods(), ['PUT']);
    expect(requests.single.url.pathSegments, _path);
    expect(requests.single.headers['Authorization'], 'Bearer token');
    expect(jsonDecode(requests.single.body), {'send_from': _email});
    expect(automatic, findsNothing);
    expect(find.text('Add network'), findsOneWidget);
    expect(find.text('From gray@example.com'), findsOneWidget);
  });

  testWidgets('Automatic clears a chosen address; picking the current choice '
      'asks nothing', (tester) async {
    setHandles(v1(sendFrom: _email, reason: 'chosen', chosenBy: 'client'));
    await openMenu(tester);
    await tap(tester, edit);
    expect(
      find.descendant(of: emailItem, matching: find.byIcon(Icons.check)),
      findsOneWidget,
    );
    await tap(tester, emailItem);
    expect(requests, isEmpty);
    await tap(tester, edit);
    await tap(tester, automatic);
    expect(methods(), ['PUT']);
    expect(jsonDecode(requests.single.body), {'send_from': null});
  });

  testWidgets('with a mouse the dropdown opens under Edit too', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    try {
      setHandles(v1());
      await sal.show(tester, const ChatPage(roomId: '!imsg:x'));
      tester.view.physicalSize = const Size(1100 * 2, 800 * 2);
      await sal.settle(tester);
      await tap(tester, menuButton);
      await tap(tester, edit);
      expect(
        tester.getRect(automatic).top,
        greaterThanOrEqualTo(tester.getRect(edit).bottom),
      );
      await tap(tester, emailItem);
      expect(jsonDecode(requests.single.body), {'send_from': _email});
    } finally {
      // Put back before the test ends, which checks it.
      debugDefaultTargetPlatformOverride = null;
    }
  });

  testWidgets('with no state event it asks the bridge as the menu opens, '
      'saying it is checking until it answers', (tester) async {
    holdGet = Completer();
    await openMenu(tester);
    expect(methods(), ['GET']);
    expect(requests.single.url.pathSegments, _path);
    expect(find.text('From: checking…'), findsOneWidget);
    expect(edit, findsNothing);
    holdGet!.complete();
    await sal.settle(tester);
    expect(find.text('From $_shown'), findsOneWidget);
    expect(edit, findsOneWidget);
    // The answer stands: opening again asks nothing.
    await tester.tapAt(Offset.zero);
    await sal.settle(tester);
    await tap(tester, menuButton);
    expect(methods(), ['GET']);
  });

  testWidgets('a bridge that is not connected leaves it not known, without '
      'Edit', (tester) async {
    getAnswer = http.Response(
      jsonEncode({'errcode': 'NET.GRAYSONS.IMESSAGE.NOT_CONNECTED'}),
      503,
    );
    await openMenu(tester);
    expect(find.text('From: not known yet'), findsOneWidget);
    expect(edit, findsNothing);
  });

  testWidgets('an SMS chat shows its address without Edit, and says why', (
    tester,
  ) async {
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
    final semantics = tester.ensureSemantics();
    await openMenu(tester);
    expect(find.text('From gray@example.com'), findsOneWidget);
    expect(edit, findsNothing);
    expect(
      spoken("From gray@example.com. SMS chats can't change this"),
      findsOneWidget,
    );
    expect(requests, isEmpty);
    semantics.dispose();
  });

  testWidgets('a 409 says why, asks again, and Edit goes', (tester) async {
    setHandles(v1());
    putAnswer = http.Response(
      jsonEncode({'errcode': 'NET.GRAYSONS.IMESSAGE.NOT_CHANGEABLE'}),
      409,
    );
    getAnswer = http.Response(jsonEncode(v1(changeable: false)), 200);
    await openMenu(tester);
    await tap(tester, edit);
    await tap(tester, emailItem);
    expect(methods(), ['PUT', 'GET']);
    expect(
      find.text(
        "Couldn't change the address: this chat can't change its address",
      ),
      findsOneWidget,
    );
    expect(find.text('From $_shown'), findsOneWidget);
    expect(edit, findsNothing);
  });

  testWidgets('a group has no From line and asks nothing', (tester) async {
    final group = addFakeChat(sal.client, '!grp:x', 'Game night');
    addFakeBridge(group);
    group.setMessages(const ['who is hosting?'], partner: _salGhost);
    addFakeSpace(sal.client, '!sp-grp:x', 'iMessage', ['!grp:x']);
    await sal.show(tester, const ChatPage(roomId: '!grp:x'));
    await tap(tester, menuButton);
    expect(find.text('Add network'), findsOneWidget);
    expect(line, findsNothing);
    expect(requests, isEmpty);
  });
}
