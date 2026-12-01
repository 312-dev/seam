// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';
import 'dart:convert';

import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pages/new_private_chat/new_private_chat.dart';
import 'package:fluffychat/pages/new_private_chat/new_private_chat_view.dart';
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
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../pages/chat_list/chat_list_fakes.dart';
import '../utils/merged_contacts/fake_rooms.dart' show setMergedContacts;

const _proxy = '/_matrix/client/unstable/net.graysons.bridge';

const _runnerXuid = '2535400000000001';
const _speedyXuid = '2535400000000002';

/// runnerkid on Grayson's Xbox friends list: a modern gamertag, and no
/// avatar yet, as `contacts` lists a friend the bridge has not seen.
const _runnerkid = {
  'id': _runnerXuid,
  'name': 'runnerkid#777',
  'identifiers': ['xbox:$_runnerXuid', 'xbox-gamertag:runnerkid#777'],
  'mxid': '@xbox_$_runnerXuid:x',
};

/// A friend only `search_users` finds.
const _speedy = {
  'id': _speedyXuid,
  'name': 'Speedy#4321',
  'identifiers': ['xbox:$_speedyXuid', 'xbox-gamertag:Speedy#4321'],
  'mxid': '@xbox_$_speedyXuid:x',
};

http.Response _json(int status, Object body) => http.Response(
  jsonEncode(body),
  status,
  headers: {'content-type': 'application/json'},
);

Map<String, Object?> _whoami(String name, String displayName) => {
  'network': {
    'displayname': displayName,
    'network_id': name,
    'network_icon': '',
  },
  'bridge_bot': '@${name}bot:x',
  'logins': [
    {'id': 'login-$name', 'space_room': '!$name-space:x'},
  ],
};

/// The homeserver's bridge proxy as New chat reaches it: Telegram, Google
/// Messages, LinkedIn and Xbox are logged in, iMessage is not set up.
/// Each bridge's `search_users` answers through [search], by bridge name.
class _FakeBridges {
  /// Every bridge request: method, bridge and endpoint, then the query
  /// for a search.
  final List<String> requests = [];

  /// What `search_users` answers on each bridge, by bridge name, for the
  /// query sent. A bridge with none answers `M_UNRECOGNIZED`, as one that
  /// cannot search does.
  final Map<String, Future<http.Response> Function(String query)> search = {};

  /// Each logged-in bridge's contact list; null for LinkedIn, which has
  /// none.
  static final _contacts = <String, List<Object?>?>{
    'xbox': [_runnerkid],
    'telegram': [
      {'id': '77', 'name': 'Spencer Tg', 'mxid': '@telegram_77:x'},
      // Names that name nobody.
      {'id': '91', 'name': ' (Telegram)', 'mxid': '@telegram_91:x'},
      {'id': '92', 'name': '  ', 'mxid': '@telegram_92:x'},
      {'id': '93', 'name': '(Telegram) ', 'mxid': '@telegram_93:x'},
    ],
    'gmessages': [],
    'linkedin': null,
  };

  /// What each bridge declares. Xbox declares neither its contact list nor
  /// its search, as it did when first deployed.
  static const _capabilities = <String, Map<String, Object?>>{
    'xbox': {
      'resolve_identifier': {
        'create_dm': true,
        'lookup_username': true,
        'contact_list': false,
        'search': false,
      },
    },
    'telegram': {},
    'gmessages': {
      'resolve_identifier': {'any_phone': true},
    },
    'linkedin': {
      'resolve_identifier': {'lookup_username': true, 'search': true},
    },
  };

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
    final endpoint = segments.skip(2).join('/');
    if (!_contacts.containsKey(bridge)) {
      return _json(404, {'errcode': 'M_UNRECOGNIZED'});
    }
    final contacts = _contacts[bridge];
    if (endpoint == 'search_users') {
      final query =
          (jsonDecode(request.body) as Map<String, Object?>)['query'] as String;
      requests.add('${request.method} $bridge $endpoint $query');
      final answer = search[bridge];
      return answer == null
          ? _json(400, {
              'errcode': 'M_UNRECOGNIZED',
              'error': 'This bridge does not support searching for users',
            })
          : answer(query);
    }
    requests.add('${request.method} $bridge $endpoint');
    return switch (endpoint) {
      'whoami' => _json(200, _whoami(bridge, bridge)),
      'contacts' =>
        contacts == null
            ? _json(404, {'errcode': 'M_UNRECOGNIZED'})
            : _json(200, {'contacts': contacts}),
      'capabilities' => _json(200, _capabilities[bridge]!),
      _ => _json(404, {'errcode': 'M_NOT_FOUND'}),
    };
  }
}

/// The real bridge calls, through [_FakeBridges], with the chat started
/// and the first message recorded instead of sent.
class _RecordingDelivery extends NewChatDelivery {
  final Client client;

  _RecordingDelivery(this.client);

  /// One entry per direct chat started: bridge and identifier.
  final List<String> started = [];
  final List<String> sent = [];

  @override
  Future<String> startChat(Client client, StartChatChoice choice) async {
    started.add('${choice.bridge.name} ${choice.identifier}');
    addFakeChat(client, '!xbox-dm:x', 'runnerkid#777');
    return '!xbox-dm:x';
  }

  @override
  Future<void> sendText(
    Room room,
    String text, {
    MessageEffect? effect,
  }) async => sent.add('${room.id}: $text');
}

void main() {
  late FakeChatListClient client;
  late _FakeBridges bridges;
  late _RecordingDelivery delivery;

  setUp(() async {
    client = await setUpFakeChatList('bridge search test');
    bridges = _FakeBridges();
    client
      ..homeserver = Uri.parse('https://hs.example')
      ..accessToken = 'token'
      ..httpClient = MockClient(bridges.handle);
    delivery = _RecordingDelivery(client);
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
          builder: (_, _) => NewPrivateChat(deeplink: null, delivery: delivery),
        ),
        GoRoute(
          path: '/rooms/:roomid',
          builder: (_, state) =>
              Scaffold(body: Text('chat ${state.pathParameters['roomid']}')),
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

  /// Types [text] into the To field and lets every search finish.
  Future<void> type(WidgetTester tester, String text) async {
    await tester.enterText(toField, text);
    await tester.pump(const Duration(milliseconds: 600));
    await tester.pumpAndSettle();
  }

  List<String> searches(String bridge) => [
    for (final request in bridges.requests)
      if (request.startsWith('POST $bridge search_users ')) request,
  ];

  testWidgets('a classic gamertag finds the friend listed with a modern one', (
    tester,
  ) async {
    // Only the contact list can find him here.
    bridges.search['xbox'] = (_) async => _json(500, {'errcode': 'M_UNKNOWN'});
    await pump(tester);
    await type(tester, 'runnerkid777');
    expect(find.text('runnerkid#777'), findsOneWidget);
    await type(tester, 'RunnerKid#7');
    expect(find.text('runnerkid#777'), findsOneWidget);
  });

  testWidgets('a chat named with a modern gamertag is found by the classic '
      'one', (tester) async {
    addFakeChat(
      client,
      '!quick:x',
      'Quick#5150',
      partner: '@xbox_2535400000000009:x',
    );
    await pump(tester);
    await type(tester, 'QUICK5150');
    expect(find.text('Quick#5150'), findsOneWidget);
  });

  testWidgets('a merged contact is found by the classic gamertag of one of '
      'its chats', (tester) async {
    addFakeChat(client, '!racer-tg:x', 'Racer Tg', partner: '@telegram_8:x');
    addFakeChat(
      client,
      '!racer-xbox:x',
      'racer#42',
      partner: '@xbox_2535400000000008:x',
    );
    setMergedContacts(client, {
      'c_racer': {
        'rooms': ['!racer-tg:x', '!racer-xbox:x'],
        'send_via': '!racer-tg:x',
        'updated': 1,
      },
    });
    await pump(tester);
    await type(tester, 'racer42');
    // The contact's one row, under the name of its send_via chat.
    expect(find.text('Racer Tg'), findsOneWidget);
    expect(find.text('racer#42'), findsNothing);
  });

  testWidgets('a friend only the search finds is listed', (tester) async {
    bridges.search['xbox'] = (query) async => _json(200, {
      'results': [if ('speedy4321'.contains(query.toLowerCase())) _speedy],
    });
    await pump(tester);
    await type(tester, 'speedy');
    expect(find.text('Speedy#4321'), findsOneWidget);
    expect(searches('xbox'), ['POST xbox search_users speedy']);
  });

  testWidgets('a friend both listed and found is one row', (tester) async {
    bridges.search['xbox'] = (_) async => _json(200, {
      'results': [
        {..._runnerkid, 'avatar_url': 'mxc://x/runnerkid'},
      ],
    });
    await pump(tester);
    await type(tester, 'runnerkid');
    expect(find.text('runnerkid#777'), findsOneWidget);
  });

  testWidgets('a search that fails does not hide the contact lists', (
    tester,
  ) async {
    bridges.search['xbox'] = (_) async =>
        _json(500, {'errcode': 'M_UNKNOWN', 'error': 'boom'});
    await pump(tester);
    await type(tester, 'spe');
    expect(searches('xbox'), ['POST xbox search_users spe']);
    expect(find.text('Spencer Tg'), findsOneWidget);
  });

  testWidgets('only Xbox is searched: a search can rename a ghost', (
    tester,
  ) async {
    // As LinkedIn answers for a profile without a first or last name, a
    // name its bridge then stores on the ghost.
    for (final bridge in ['linkedin', 'telegram', 'gmessages']) {
      bridges.search[bridge] = (_) async => _json(200, {
        'results': [
          {'id': 'ACoAA1', 'name': ' (LinkedIn)', 'mxid': '@linkedin_1:x'},
        ],
      });
    }
    bridges.search['xbox'] = (_) async => _json(200, {
      'results': [_speedy],
    });
    await pump(tester);
    await type(tester, 'spee');
    await type(tester, 'speedy');
    expect(searches('linkedin'), isEmpty);
    expect(searches('telegram'), isEmpty);
    expect(searches('gmessages'), isEmpty);
    expect(searches('xbox'), [
      'POST xbox search_users spee',
      'POST xbox search_users speedy',
    ]);
    expect(find.text('Speedy#4321'), findsOneWidget);
  });

  testWidgets('a bridge that cannot search is not asked again', (tester) async {
    await pump(tester);
    await type(tester, 'spe');
    await type(tester, 'spee');
    await type(tester, 'speedy');
    expect(searches('xbox'), ['POST xbox search_users spe']);
  });

  testWidgets('two letters do not search the bridges', (tester) async {
    bridges.search['xbox'] = (_) async => _json(200, {'results': []});
    await pump(tester);
    await type(tester, 's');
    await type(tester, 'sp');
    expect(searches('xbox'), isEmpty);
  });

  testWidgets('the search waits for typing to pause half a second', (
    tester,
  ) async {
    bridges.search['xbox'] = (_) async => _json(200, {'results': []});
    await pump(tester);
    await tester.enterText(toField, 'runner');
    await tester.pump(const Duration(milliseconds: 450));
    expect(searches('xbox'), isEmpty);
    await tester.pump(const Duration(milliseconds: 100));
    expect(searches('xbox'), ['POST xbox search_users runner']);
    await tester.pumpAndSettle();
  });

  testWidgets('a contact whose name names nobody is not listed', (
    tester,
  ) async {
    await pump(tester);
    await type(tester, 'telegram');
    expect(find.byType(NewChatPersonTile), findsNothing);
    expect(find.textContaining('(Telegram)'), findsNothing);
  });

  testWidgets("a contact without a name goes by its ghost's name in a chat", (
    tester,
  ) async {
    final club = addFakeChat(client, '!club:x', 'Book club');
    club.setState(
      StrippedStateEvent(
        type: EventTypes.RoomMember,
        content: {'membership': 'join', 'displayname': 'Priya Raman'},
        senderId: '@telegram_91:x',
        stateKey: '@telegram_91:x',
      ),
    );
    await pump(tester);
    await type(tester, 'priya');
    expect(find.text('Priya Raman'), findsOneWidget);
  });

  testWidgets("an older query's answer does not replace a newer one's", (
    tester,
  ) async {
    final answers = <String, Completer<http.Response>>{};
    bridges.search['xbox'] = (query) =>
        (answers[query] = Completer<http.Response>()).future;
    await pump(tester);
    await tester.enterText(toField, 'spe');
    await tester.pump(const Duration(milliseconds: 550));
    await tester.enterText(toField, 'speedy');
    await tester.pump(const Duration(milliseconds: 600));
    expect(searches('xbox'), [
      'POST xbox search_users spe',
      'POST xbox search_users speedy',
    ]);
    answers['speedy']!.complete(
      _json(200, {
        'results': [_speedy],
      }),
    );
    await tester.pumpAndSettle();
    expect(find.text('Speedy#4321'), findsOneWidget);
    // The search for "spe" answers last, with someone "speedy" does not
    // match.
    answers['spe']!.complete(
      _json(200, {
        'results': [
          {'id': '2535400000000003', 'name': 'Spectre#1'},
        ],
      }),
    );
    await tester.pumpAndSettle();
    expect(find.text('Speedy#4321'), findsOneWidget);
    expect(find.text('Spectre#1'), findsNothing);
  });

  testWidgets('a chat with an Xbox friend starts from their xuid', (
    tester,
  ) async {
    await pump(tester);
    await type(tester, 'runnerkid');
    await tester.tap(find.text('runnerkid#777'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const ValueKey('compose-message')), 'gg');
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('compose-send')));
    await tester.pumpAndSettle();
    expect(delivery.started, ['xbox $_runnerXuid']);
    expect(delivery.sent, ['!xbox-dm:x: gg']);
  });
}
