// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

// ignore_for_file: depend_on_referenced_packages

import 'dart:async';
import 'dart:convert';

import 'package:fluffychat/pages/chat/chat.dart';
import 'package:fluffychat/utils/send_warning/imessage_handles_contract.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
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

/// As the app shows it, a no-break space keeping the number on one line.
const _shown = '(404)\u00a0555-0112';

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

/// The "From" item nested under the selected iMessage network in the
/// network menu and the submenu of addresses it opens, a page in the menu's
/// place on a phone and a cascade beside it in a wide window, in Sal's
/// iMessage chat, against the bridge's contract v1 through a fake HTTP
/// client.
void main() {
  late OnlineStatusFixture sal;
  final requests = <http.Request>[];

  /// What the bridge answers a GET, and a PUT, with; completers hold the
  /// answers back.
  late http.Response getAnswer;
  late http.Response putAnswer;
  Completer<void>? holdGet;
  Completer<void>? holdPut;

  final menuButton = find.byKey(const ValueKey('network-menu-button'));
  final imessageRow = find.byKey(const ValueKey('network-!imsg:x'));
  final item = find.byKey(const ValueKey('send-from-item'));
  final back = find.byKey(const ValueKey('send-from-back'));
  final automatic = find.byKey(const ValueKey('send-from-automatic'));
  final emailItem = find.byKey(const ValueKey('send-from-$_email'));
  final addNetwork = find.text('Add network');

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
    holdPut = null;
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
        await holdPut?.future;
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

  /// Opens the menu in a 1100 by 800 window on Windows, then runs [body]
  /// and puts the platform back, which the test checks at its end.
  Future<void> onDesktop(
    WidgetTester tester,
    Future<void> Function() body,
  ) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    try {
      await sal.show(tester, const ChatPage(roomId: '!imsg:x'));
      tester.view.physicalSize = const Size(1100 * 2, 800 * 2);
      await sal.settle(tester);
      await tap(tester, menuButton);
      await body();
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  }

  List<String> methods() => [for (final r in requests) r.method];

  Finder inItem(Finder matching) =>
      find.descendant(of: item, matching: matching);

  final chevron = find.byIcon(Icons.chevron_right);

  /// Whether a semantics node's label says [text], as the From item's does
  /// with why.
  Finder spoken(String text) =>
      find.bySemanticsLabel(RegExp(RegExp.escape(text)));

  testWidgets('a From item of its own sits right under the selected iMessage '
      'row, lined up with its name, with a chevron, without asking the '
      'bridge', (tester) async {
    setHandles(v1());
    final semantics = tester.ensureSemantics();
    await openMenu(tester);
    expect(inItem(find.text('From $_shown')), findsOneWidget);
    expect(
      find.descendant(of: imessageRow, matching: find.textContaining('From')),
      findsNothing,
    );
    expect(find.text('Edit'), findsNothing);
    expect(inItem(chevron), findsOneWidget);
    expect(inItem(find.byIcon(Icons.subdirectory_arrow_right)), findsOneWidget);
    final row = tester.getRect(imessageRow);
    final rect = tester.getRect(item);
    expect(rect.top, row.bottom);
    expect(rect.height, 48);
    // Its text starts where the network's name does.
    expect(
      tester.getTopLeft(inItem(find.text('From $_shown'))).dx,
      tester
          .getTopLeft(
            find.descendant(of: imessageRow, matching: find.text('iMessage')),
          )
          .dx,
    );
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
    expect(item, findsNothing);
    // The row itself still picks the network.
    await tap(tester, imessageRow);
    await tap(tester, menuButton);
    expect(item, findsOneWidget);
    // Past the merge suggestions the switch scheduled.
    await tester.pump(const Duration(seconds: 4));
  });

  testWidgets('on a phone it opens a page of addresses in the menu\'s place; '
      'a pick PUTs it, back in the menu with progress for a chevron', (
    tester,
  ) async {
    setHandles(v1());
    putAnswer = http.Response(
      jsonEncode(v1(sendFrom: _email, reason: 'chosen', chosenBy: 'client')),
      200,
    );
    holdPut = Completer();
    await openMenu(tester);
    final menuTop = tester.getRect(imessageRow).top;
    await tap(tester, item);
    expect(imessageRow, findsNothing);
    expect(addNetwork, findsNothing);
    expect(back, findsOneWidget);
    expect(
      find.descendant(of: back, matching: find.byIcon(Icons.chevron_left)),
      findsOneWidget,
    );
    expect(
      find.descendant(of: back, matching: find.text('From')),
      findsOneWidget,
    );
    // The back row is where the menu's first row was.
    expect(tester.getRect(back).top, menuTop);
    expect(find.text('The address Sal writes to'), findsOneWidget);
    expect(find.text('Sal wrote to this'), findsOneWidget);
    expect(
      find.descendant(of: automatic, matching: find.byIcon(Icons.check)),
      findsOneWidget,
    );
    await tap(tester, emailItem);
    expect(methods(), ['PUT']);
    expect(requests.single.url.pathSegments, _path);
    expect(requests.single.headers['Authorization'], 'Bearer token');
    expect(jsonDecode(requests.single.body), {'send_from': _email});
    expect(automatic, findsNothing);
    expect(imessageRow, findsOneWidget);
    expect(addNetwork, findsOneWidget);
    expect(inItem(find.byType(CircularProgressIndicator)), findsOneWidget);
    expect(inItem(chevron), findsNothing);
    holdPut!.complete();
    await sal.settle(tester);
    expect(inItem(find.text('From gray@example.com')), findsOneWidget);
    expect(inItem(chevron), findsOneWidget);
    expect(inItem(find.byType(CircularProgressIndicator)), findsNothing);
  });

  testWidgets('the page\'s back row returns to the menu, asking nothing', (
    tester,
  ) async {
    setHandles(v1());
    await openMenu(tester);
    await tap(tester, item);
    await tap(tester, back);
    expect(back, findsNothing);
    expect(item, findsOneWidget);
    expect(addNetwork, findsOneWidget);
    expect(requests, isEmpty);
  });

  testWidgets('Automatic clears a chosen address; picking the current choice '
      'asks nothing', (tester) async {
    setHandles(v1(sendFrom: _email, reason: 'chosen', chosenBy: 'client'));
    await openMenu(tester);
    await tap(tester, item);
    expect(
      find.descendant(of: emailItem, matching: find.byIcon(Icons.check)),
      findsOneWidget,
    );
    await tap(tester, emailItem);
    expect(requests, isEmpty);
    await tap(tester, item);
    await tap(tester, automatic);
    expect(methods(), ['PUT']);
    expect(jsonDecode(requests.single.body), {'send_from': null});
  });

  testWidgets('in a wide window the addresses cascade beside the menu, '
      'leaving it open and uncovered', (tester) async {
    setHandles(v1());
    putAnswer = http.Response(
      jsonEncode(v1(sendFrom: _email, reason: 'chosen', chosenBy: 'client')),
      200,
    );
    await onDesktop(tester, () async {
      final rect = tester.getRect(item);
      await tap(tester, item);
      expect(imessageRow, findsOneWidget);
      expect(back, findsNothing);
      final sub = tester.getRect(automatic);
      final menu = tester.getRect(imessageRow);
      expect(
        sub.right <= menu.left || sub.left >= menu.right,
        isTrue,
        reason: 'the submenu $sub covers the menu $menu',
      );
      // Its first row level with the From item.
      expect(sub.top, rect.top);
      await tap(tester, emailItem);
      expect(jsonDecode(requests.single.body), {'send_from': _email});
      expect(automatic, findsNothing);
      expect(addNetwork, findsOneWidget);
      expect(inItem(find.text('From gray@example.com')), findsOneWidget);
    });
  });

  testWidgets('the right arrow opens the cascade; the left arrow and Escape '
      'close it, leaving the menu open', (tester) async {
    setHandles(v1());
    await onDesktop(tester, () async {
      Future<void> key(LogicalKeyboardKey key) async {
        await tester.sendKeyEvent(key);
        await sal.settle(tester);
      }

      Focus.of(
        tester.element(inItem(find.text('From $_shown'))),
      ).requestFocus();
      await sal.settle(tester);
      await key(LogicalKeyboardKey.arrowRight);
      expect(automatic, findsOneWidget);
      await key(LogicalKeyboardKey.arrowLeft);
      expect(automatic, findsNothing);
      expect(item, findsOneWidget);
      await key(LogicalKeyboardKey.arrowRight);
      expect(automatic, findsOneWidget);
      await key(LogicalKeyboardKey.escape);
      expect(automatic, findsNothing);
      expect(item, findsOneWidget);
      expect(requests, isEmpty);
    });
  });

  testWidgets('with no state event it asks the bridge as the menu opens, '
      'disabled and checking until it answers', (tester) async {
    holdGet = Completer();
    await openMenu(tester);
    expect(methods(), ['GET']);
    expect(requests.single.url.pathSegments, _path);
    expect(inItem(find.text('From: checking…')), findsOneWidget);
    expect(inItem(chevron), findsNothing);
    await tap(tester, item);
    expect(back, findsNothing);
    expect(item, findsOneWidget);
    holdGet!.complete();
    await sal.settle(tester);
    expect(inItem(find.text('From $_shown')), findsOneWidget);
    expect(inItem(chevron), findsOneWidget);
    // The answer stands: opening again asks nothing.
    await tester.tapAt(Offset.zero);
    await sal.settle(tester);
    await tap(tester, menuButton);
    expect(methods(), ['GET']);
  });

  testWidgets('a bridge that is not connected leaves it not known and '
      'disabled', (tester) async {
    getAnswer = http.Response(
      jsonEncode({'errcode': 'NET.GRAYSONS.IMESSAGE.NOT_CONNECTED'}),
      503,
    );
    await openMenu(tester);
    expect(inItem(find.text('From: not known yet')), findsOneWidget);
    expect(inItem(chevron), findsNothing);
    await tap(tester, item);
    expect(back, findsNothing);
  });

  testWidgets('an SMS chat shows its address disabled, without a chevron, '
      'and says why', (tester) async {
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
    expect(inItem(find.text('From gray@example.com')), findsOneWidget);
    expect(inItem(chevron), findsNothing);
    expect(find.byTooltip("SMS chats can't change this"), findsOneWidget);
    expect(
      spoken("From gray@example.com. SMS chats can't change this"),
      findsOneWidget,
    );
    await tap(tester, item);
    expect(back, findsNothing);
    expect(requests, isEmpty);
    semantics.dispose();
  });

  testWidgets('a 409 says why in a snackbar, asks again, and the item turns '
      'disabled', (tester) async {
    setHandles(v1());
    putAnswer = http.Response(
      jsonEncode({'errcode': 'NET.GRAYSONS.IMESSAGE.NOT_CHANGEABLE'}),
      409,
    );
    getAnswer = http.Response(jsonEncode(v1(changeable: false)), 200);
    await openMenu(tester);
    await tap(tester, item);
    await tap(tester, emailItem);
    expect(methods(), ['PUT', 'GET']);
    expect(
      find.text(
        "Couldn't change the address: this chat can't change its address",
      ),
      findsOneWidget,
    );
    expect(inItem(find.text('From $_shown')), findsOneWidget);
    expect(inItem(chevron), findsNothing);
  });

  testWidgets('a group has no From item and asks nothing', (tester) async {
    final group = addFakeChat(sal.client, '!grp:x', 'Game night');
    addFakeBridge(group);
    group.setMessages(const ['who is hosting?'], partner: _salGhost);
    addFakeSpace(sal.client, '!sp-grp:x', 'iMessage', ['!grp:x']);
    await sal.show(tester, const ChatPage(roomId: '!grp:x'));
    await tap(tester, menuButton);
    expect(addNetwork, findsOneWidget);
    expect(item, findsNothing);
    expect(requests, isEmpty);
  });
}
