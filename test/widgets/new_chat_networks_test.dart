// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

// ignore_for_file: implementation_imports

import 'dart:async';
import 'dart:convert';

import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pages/new_private_chat/new_private_chat.dart';
import 'package:fluffychat/utils/message_effects.dart';
import 'package:fluffychat/utils/new_chat/new_chat_search.dart';
import 'package:fluffychat/utils/new_chat/new_group.dart';
import 'package:fluffychat/widgets/matrix.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:matrix/matrix.dart';
import 'package:matrix/src/models/timeline_chunk.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../pages/chat_list/chat_list_fakes.dart';

const _proxy = '/_matrix/client/unstable/net.graysons.bridge';

/// A number as typed into the To field, and as the bridges know it.
const _typed = '(404) 555-0168';
const _number = '+14045550168';

/// The ghost Google Messages lists Sal as.
const _salGhost = '@gmessages_1.42:x';

http.Response _json(int status, Object body) => http.Response(
  jsonEncode(body),
  status,
  headers: {'content-type': 'application/json'},
);

/// The homeserver's bridge proxy as Grayson's account answers it on
/// 2026-12-03: iMessage looks up numbers and emails and lists no contacts
/// (`contacts` is 404 `M_UNRECOGNIZED`); Google Messages lists Sal, whose
/// number is [_number]. The other bridges New Chat tries are not set up.
class _Bridges {
  /// Every bridge request: method, bridge and endpoint.
  final List<String> requests = [];

  /// What `resolve_identifier` answers, by bridge name; a bridge with none
  /// answers `M_NOT_FOUND`.
  final Map<String, Future<http.Response> Function()> resolve = {};

  Future<http.Response> handle(http.Request request) async {
    final path = request.url.path;
    if (path == '/_matrix/client/v3/user_directory/search') {
      return _json(200, {'limited': false, 'results': []});
    }
    if (!path.startsWith('$_proxy/')) {
      return _json(404, {'errcode': 'M_UNRECOGNIZED'});
    }
    final segments = path.substring(_proxy.length + 1).split('/');
    final bridge = segments.first;
    final endpoint = segments.skip(2).map(Uri.decodeComponent).join('/');
    if (bridge != 'imessage' && bridge != 'gmessages') {
      return _json(502, {'errcode': 'M_UNKNOWN', 'error': 'not set up'});
    }
    requests.add('${request.method} $bridge $endpoint');
    if (endpoint == 'whoami') {
      return _json(200, {
        'network': {
          'displayname': bridge == 'imessage' ? 'iMessage' : 'Google Messages',
          'network_id': bridge,
        },
        'bridge_bot': '@${bridge}bot:x',
        'logins': [
          {'id': 'login-$bridge'},
        ],
      });
    }
    if (endpoint == 'capabilities') {
      return _json(200, {
        'resolve_identifier': {
          'create_dm': true,
          'lookup_phone': true,
          if (bridge == 'imessage') 'lookup_email': true,
          if (bridge == 'gmessages') 'contact_list': true,
        },
      });
    }
    if (endpoint == 'contacts') {
      return bridge == 'imessage'
          ? _json(404, {
              'errcode': 'M_UNRECOGNIZED',
              'error': 'This bridge does not support listing contacts',
            })
          : _json(200, {
              'contacts': [
                {
                  'id': '1.42',
                  'name': 'Sal',
                  'identifiers': ['tel:$_number'],
                  'mxid': _salGhost,
                },
              ],
            });
    }
    if (endpoint == 'resolve_identifier/$_number') {
      final answer = resolve[bridge];
      return answer == null
          ? _json(404, {'errcode': 'M_NOT_FOUND', 'error': 'not found'})
          : answer();
    }
    return _json(404, {'errcode': 'M_UNRECOGNIZED'});
  }
}

/// The real bridge calls, with the first message dropped instead of sent
/// and an existing chat's history empty.
class _Delivery extends NewChatDelivery {
  @override
  Future<void> sendText(
    Room room,
    String text, {
    MessageEffect? effect,
  }) async {}

  @override
  Future<Timeline> openTimeline(
    ExistingChat chat, {
    void Function()? onUpdate,
  }) async => Timeline(
    room: chat.room,
    chunk: TimelineChunk(events: []),
  );
}

/// New Chat for a number that a Google Messages contact has, through the
/// real bridge calls: every network that takes phone numbers is asked
/// about it once the contact is picked, iMessage included though it lists
/// no contacts.
void main() {
  late FakeChatListClient client;
  late _Bridges bridges;

  setUp(() async {
    client = await setUpFakeChatList('new chat networks test');
    bridges = _Bridges();
    client
      ..homeserver = Uri.parse('https://hs.example')
      ..accessToken = 'token'
      ..httpClient = MockClient(bridges.handle);
  });

  tearDown(() => tearDownFakeChatList(client));

  Future<void> pump(WidgetTester tester) async {
    tester.view.physicalSize = const Size(1200, 3000);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    final prefs = await SharedPreferences.getInstance();
    final router = GoRouter(
      routes: [
        GoRoute(
          path: '/',
          builder: (_, _) =>
              NewPrivateChat(deeplink: null, delivery: _Delivery()),
        ),
      ],
    );
    await tester.pumpWidget(
      Provider<MatrixState>.value(
        value: FakeMatrix(client, prefs),
        child: MaterialApp.router(
          localizationsDelegates: L10n.localizationsDelegates,
          supportedLocales: L10n.supportedLocales,
          routerConfig: router,
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  final toField = find.byKey(const ValueKey('compose-to'));
  final messageField = find.byKey(const ValueKey('compose-message'));
  final networks = find.byKey(const ValueKey('compose-networks'));
  Finder network(String name) =>
      find.descendant(of: networks, matching: find.byTooltip(name));
  final checkFailed = find.textContaining("Couldn't check");

  String? composerHint(WidgetTester tester) =>
      tester.widget<TextField>(messageField).decoration?.hintText;

  /// Types the number and taps the one row it finds: Sal, from Google
  /// Messages' contact list.
  Future<void> pickSal(WidgetTester tester) async {
    await tester.enterText(toField, _typed);
    await tester.pump(const Duration(milliseconds: 600));
    await tester.pumpAndSettle();
    expect(find.text('Sal'), findsOneWidget);
    await tester.tap(find.text('Sal'));
    await tester.pumpAndSettle();
  }

  Future<http.Response> reaches() async =>
      _json(200, {'id': 'tel:$_number', 'mxid': '@imessage_sal:x'});

  testWidgets('a Google Messages contact iMessage also reaches gets the '
      'switcher with both; iMessage lists no contacts and is asked all the '
      'same', (tester) async {
    bridges.resolve['imessage'] = reaches;
    await pump(tester);
    await pickSal(tester);
    expect(
      bridges.requests,
      contains('GET imessage resolve_identifier/$_number'),
    );
    // Google Messages lists Sal, so it is not asked.
    expect(
      bridges.requests,
      isNot(contains('GET gmessages resolve_identifier/$_number')),
    );
    expect(networks, findsOneWidget);
    expect(network('iMessage'), findsOneWidget);
    expect(network('Google Messages'), findsOneWidget);
    // No chat with Sal yet: the first network in the switcher's order.
    expect(composerHint(tester), 'iMessage');
    expect(checkFailed, findsNothing);
  });

  testWidgets('with a Google Messages chat with Sal, the switcher starts on '
      'it and offers iMessage', (tester) async {
    final chat = addFakeChat(client, '!sal-gm:x', 'Sal', partner: _salGhost);
    addFakeBridge(chat, bot: '@gmessagesbot:x', network: 'Google Messages');
    bridges.resolve['imessage'] = reaches;
    await pump(tester);
    await pickSal(tester);
    expect(network('iMessage'), findsOneWidget);
    expect(network('Google Messages'), findsOneWidget);
    expect(composerHint(tester), 'Google Messages');
  });

  testWidgets('a number only Google Messages reaches: no switcher and no '
      'failure line', (tester) async {
    await pump(tester);
    await pickSal(tester);
    expect(
      bridges.requests,
      contains('GET imessage resolve_identifier/$_number'),
    );
    expect(networks, findsNothing);
    expect(checkFailed, findsNothing);
    expect(composerHint(tester), 'Google Messages');
  });

  testWidgets('iMessage failing to answer shows as failed, with a retry', (
    tester,
  ) async {
    bridges.resolve['imessage'] = () async => _json(500, {
      'errcode': 'M_UNKNOWN',
      'error': 'Internal error resolving identifier',
    });
    await pump(tester);
    await pickSal(tester);
    expect(
      find.text(
        "Couldn't check Sal on iMessage: Internal error resolving identifier",
      ),
      findsOneWidget,
    );
    expect(find.byTooltip('Try again'), findsOneWidget);
    expect(networks, findsNothing);
  });

  testWidgets('iMessage not answering in time shows as failed', (tester) async {
    final never = Completer<http.Response>();
    bridges.resolve['imessage'] = () => never.future;
    await pump(tester);
    await tester.enterText(toField, _typed);
    await tester.pump(const Duration(milliseconds: 600));
    for (var i = 0; i < 5; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
    // iMessage is asked as the number is typed.
    await tester.tap(find.text('Sal'));
    await tester.pump();
    expect(checkFailed, findsNothing);
    // The request gives up after BridgeProvisioning.timeout.
    await tester.pump(const Duration(seconds: 21));
    await tester.pumpAndSettle();
    expect(
      find.textContaining("Couldn't check Sal on iMessage: "),
      findsOneWidget,
    );
    expect(networks, findsNothing);
  });

  testWidgets('New Chat opened again while the bridges are remembered asks '
      'iMessage again', (tester) async {
    bridges.resolve['imessage'] = reaches;
    await pump(tester);
    await tester.pumpWidget(const SizedBox());
    await tester.pumpAndSettle();
    bridges.requests.clear();
    await pump(tester);
    await pickSal(tester);
    // The bridges and their lists come from BridgeDirectory's memory.
    expect(bridges.requests, ['GET imessage resolve_identifier/$_number']);
    expect(network('iMessage'), findsOneWidget);
    expect(network('Google Messages'), findsOneWidget);
  });
}
