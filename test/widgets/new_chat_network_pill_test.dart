// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

// ignore_for_file: implementation_imports

import 'dart:async';
import 'dart:convert';

import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pages/new_private_chat/new_private_chat.dart';
import 'package:fluffychat/pages/new_private_chat/new_private_chat_view.dart';
import 'package:fluffychat/utils/chat_visibility.dart';
import 'package:fluffychat/utils/message_effects.dart';
import 'package:fluffychat/utils/new_chat/new_chat_people.dart';
import 'package:fluffychat/utils/new_chat/new_chat_search.dart';
import 'package:fluffychat/utils/new_chat/new_group.dart';
import 'package:fluffychat/widgets/avatar.dart';
import 'package:fluffychat/widgets/matrix.dart';
import 'package:flutter/rendering.dart';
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
import '../utils/merged_contacts/fake_rooms.dart' show setMergedContacts;

const _proxy = '/_matrix/client/unstable/net.graysons.bridge';

const _sal = '+14045550142';
const _pat = '+14045550177';
const _typed = '+14045550168';

http.Response _json(int status, Object body) => http.Response(
  jsonEncode(body),
  status,
  headers: {'content-type': 'application/json'},
);

Future<http.Response> _notFound() async =>
    _json(404, {'errcode': 'M_NOT_FOUND', 'error': 'not found'});

/// The bridge proxy with iMessage and Telegram, which look numbers up and
/// list no contacts, and Google Messages, which lists [contacts].
class _Bridges {
  /// Every `resolve_identifier`, as bridge and number.
  final List<String> resolved = [];

  /// Google Messages' contact list.
  List<Map<String, Object?>> contacts = [];

  /// What `resolve_identifier` answers, by bridge and number; anything
  /// else is `M_NOT_FOUND`.
  final Map<String, Future<http.Response> Function()> answers = {};

  static const _names = {
    'imessage': 'iMessage',
    'gmessages': 'Google Messages',
    'telegram': 'Telegram',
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
    final endpoint = segments.skip(2).map(Uri.decodeComponent).join('/');
    if (!_names.containsKey(bridge)) {
      return _json(502, {'errcode': 'M_UNKNOWN', 'error': 'not set up'});
    }
    switch (endpoint) {
      case 'whoami':
        return _json(200, {
          'network': {'displayname': _names[bridge], 'network_id': bridge},
          'bridge_bot': '@${bridge}bot:x',
          'logins': [
            {'id': 'login-$bridge'},
          ],
        });
      case 'capabilities':
        return _json(200, {
          'resolve_identifier': {'create_dm': true, 'lookup_phone': true},
        });
      case 'contacts':
        return bridge == 'gmessages'
            ? _json(200, {'contacts': contacts})
            : _json(404, {'errcode': 'M_UNRECOGNIZED'});
    }
    if (endpoint.startsWith('resolve_identifier/')) {
      final number = endpoint.substring('resolve_identifier/'.length);
      resolved.add('$bridge $number');
      return (answers['$bridge $number'] ?? _notFound)();
    }
    return _json(404, {'errcode': 'M_UNRECOGNIZED'});
  }
}

Map<String, Object?> _contact(String id, String name, String phone) => {
  'id': id,
  'name': name,
  'identifiers': ['tel:$phone'],
  'mxid': '@gmessages_$id:x',
};

Future<http.Response> Function() _reaches(String bridge, String number) =>
    () async => _json(200, {
      'id': 'tel:$number',
      'mxid': '@${bridge}_${number.substring(1)}:x',
    });

class _Delivery extends NewChatDelivery {
  /// One entry per message sent: room and text.
  final sent = <String>[];

  @override
  Future<void> sendText(
    Room room,
    String text, {
    MessageEffect? effect,
  }) async => sent.add('${room.id}: $text');

  @override
  Future<Timeline> openTimeline(
    ExistingChat chat, {
    void Function()? onUpdate,
  }) async => Timeline(
    room: chat.room,
    chunk: TimelineChunk(events: []),
  );
}

/// New Chat asks the user's phone networks about the people it lists as
/// the user types, and a person on two or more networks gets a network
/// pill at the end of their row.
void main() {
  late FakeChatListClient client;
  late _Bridges bridges;
  late _Delivery delivery;

  setUp(() async {
    client = await setUpFakeChatList('new chat network pill test');
    delivery = _Delivery();
    bridges = _Bridges()
      ..contacts = [_contact('sal', 'Sal', _sal), _contact('pat', 'Pat', _pat)];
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
          builder: (_, _) => NewPrivateChat(deeplink: null, delivery: delivery),
        ),
        GoRoute(
          path: '/rooms/:roomid',
          builder: (_, state) =>
              Scaffold(body: Text('chat ${state.pathParameters['roomid']}')),
        ),
        GoRoute(
          path: '/rooms/contact/:id',
          builder: (_, state) =>
              Scaffold(body: Text('contact ${state.pathParameters['id']}')),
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
  Finder pill(String key) => find.byKey(ValueKey('network-pill-$key'));
  Finder chip(String key) => find.byKey(ValueKey('recipient-chip-$key'));
  final spinner = find.byKey(const ValueKey('network-checking'));
  Finder chevron(String key) => find.descendant(
    of: pill(key),
    matching: find.byKey(const ValueKey('network-pill-chevron')),
  );
  final menuItems = find.byWidgetPredicate(
    (widget) =>
        widget is PopupMenuItem && '${widget.key}'.contains("'network-menu-"),
  );

  String? composerHint(WidgetTester tester) =>
      tester.widget<TextField>(messageField).decoration?.hintText;

  /// Types [text] and lets typing pause, so the results are made.
  Future<void> type(WidgetTester tester, String text) async {
    await tester.enterText(toField, text);
    await tester.pump(const Duration(milliseconds: 600));
    await tester.pumpAndSettle();
  }

  /// Sal with a chat on iMessage and one on Google Messages, the Google
  /// Messages one newer unless [imessageNewer].
  void addSalOnBoth({bool imessageNewer = false}) {
    final now = DateTime(2026, 12, 3, 12);
    final im = addFakeChat(
      client,
      '!sal-im:x',
      'Sal',
      partner: '@imessage_sal:x',
      lastMessageTime: now.subtract(Duration(hours: imessageNewer ? 2 : 30)),
    );
    addFakeBridge(im, bot: '@imessagebot:x', network: 'iMessage');
    final gm = addFakeChat(
      client,
      '!sal-gm:x',
      'Sal',
      partner: '@gmessages_sal:x',
      lastMessageTime: now.subtract(Duration(hours: imessageNewer ? 30 : 2)),
    );
    addFakeBridge(gm, bot: '@gmessagesbot:x', network: 'Google Messages');
    bridges.answers['imessage $_sal'] = () async => _json(200, {
      'id': 'tel:$_sal',
      'mxid': '@imessage_sal:x',
      'dm_room_mxid': '!sal-im:x',
    });
  }

  testWidgets('a number is asked about on every phone network as it is '
      'typed, and a person two networks reach gets the pill', (tester) async {
    final handle = tester.ensureSemantics();
    bridges.answers['imessage $_sal'] = _reaches('imessage', _sal);
    await pump(tester);
    await type(tester, '(404) 555-0142');
    // Nobody picked: the networks were asked about the row.
    expect(chip(_sal), findsNothing);
    expect(
      bridges.resolved,
      unorderedEquals(['imessage $_sal', 'telegram $_sal']),
    );
    expect(pill(_sal), findsOneWidget);
    // No chat with Sal yet: the switcher's first network, iMessage.
    expect(find.bySemanticsLabel('Network: iMessage, change'), findsOneWidget);
    // Only its logo, no name.
    expect(
      find.descendant(of: pill(_sal), matching: find.text('iMessage')),
      findsNothing,
    );
    handle.dispose();
  });

  testWidgets('a person only one network reaches gets a pill that does not '
      'open, its chevron disabled; one still being asked shows a spinner in '
      'the pill', (tester) async {
    final handle = tester.ensureSemantics();
    final never = Completer<http.Response>();
    bridges.answers['imessage $_sal'] = () => never.future;
    await pump(tester);
    // Not settled: the spinner turns until iMessage gives up.
    await tester.enterText(toField, '404 555');
    await tester.pump(const Duration(milliseconds: 600));
    for (var i = 0; i < 5; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
    // Sal: iMessage has not answered.
    expect(find.descendant(of: pill(_sal), matching: spinner), findsOneWidget);
    expect(find.bySemanticsLabel('Checking networks'), findsOneWidget);
    // Pat: Google Messages only, now that iMessage and Telegram answered
    // that they do not reach Pat.
    final patPill = find.bySemanticsLabel('Network: Google Messages');
    expect(patPill, findsOneWidget);
    final data = tester.getSemantics(patPill).getSemanticsData();
    expect(data.flagsCollection.isButton, isFalse);
    expect(data.hasAction(SemanticsAction.tap), isFalse);
    expect(
      find.bySemanticsLabel('Network: Google Messages, change'),
      findsNothing,
    );
    final colors = Theme.of(tester.element(pill(_pat))).colorScheme;
    expect(
      tester.widget<Icon>(chevron(_pat)).color,
      colors.onSurface.withValues(alpha: 0.38),
    );
    expect(
      find.descendant(of: pill(_pat), matching: find.byType(InkWell)),
      findsNothing,
    );
    await tester.tap(pill(_pat), warnIfMissed: false);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(menuItems, findsNothing);
    expect(chip(_pat), findsNothing);
    // The lookup gives up after BridgeProvisioning.timeout.
    await tester.pump(const Duration(seconds: 21));
    await tester.pumpAndSettle();
    handle.dispose();
  });

  testWidgets('a person one network reaches keeps the chevron while another '
      'failed to answer, whose menu asks it again', (tester) async {
    final handle = tester.ensureSemantics();
    bridges.answers['imessage $_pat'] = () async =>
        _json(500, {'errcode': 'M_UNKNOWN', 'error': 'Internal error'});
    await pump(tester);
    await type(tester, '(404) 555-0177');
    expect(
      find.bySemanticsLabel('Network: Google Messages, change'),
      findsOneWidget,
    );
    final colors = Theme.of(tester.element(pill(_pat))).colorScheme;
    expect(tester.widget<Icon>(chevron(_pat)).color, colors.onSurfaceVariant);
    await tester.tap(pill(_pat));
    await tester.pumpAndSettle();
    expect(
      [
        for (final item in tester.widgetList<PopupMenuItem>(menuItems))
          item.key,
      ],
      [
        const ValueKey('network-menu-bridge:gmessages'),
        const ValueKey('network-menu-miss-imessage'),
        const ValueKey('network-menu-miss-telegram'),
      ],
    );
    expect(find.text("Couldn't check"), findsOneWidget);
    expect(find.text('Not on Telegram'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('network-menu-miss-imessage')));
    await tester.pumpAndSettle();
    expect(
      bridges.resolved.where((asked) => asked == 'imessage $_pat'),
      hasLength(2),
    );
    handle.dispose();
  });

  testWidgets('every row\'s network logo, and the spinner of one still being '
      'asked, starts at the same x', (tester) async {
    final never = Completer<http.Response>();
    // Sal: a chat on iMessage and one on Google Messages, linked.
    final now = DateTime(2026, 12, 3, 12);
    for (final (id, bridge, name, hours) in [
      ('!sal-im:x', 'imessage', 'iMessage', 30),
      ('!sal-gm:x', 'gmessages', 'Google Messages', 2),
    ]) {
      final room = addFakeChat(
        client,
        id,
        'Sal',
        partner: '@${bridge}_14045550142:x',
        lastMessageTime: now.subtract(Duration(hours: hours)),
      );
      addFakeBridge(room, bot: '@${bridge}bot:x', network: name);
    }
    setMergedContacts(client, {
      'c_sal': {
        'rooms': ['!sal-im:x', '!sal-gm:x'],
        'send_via': '!sal-gm:x',
        'updated': 1,
      },
    });
    // Quinn: a chat on Telegram, with no number to ask about.
    final quinn = addFakeChat(
      client,
      '!quinn-tg:x',
      'Quinn',
      partner: '@telegram_404555777:x',
    );
    addFakeBridge(quinn, bot: '@telegrambot:x', network: 'Telegram');
    for (final (bridge, name, children) in [
      ('imessage', 'iMessage', ['!sal-im:x']),
      ('gmessages', 'Google Messages', ['!sal-gm:x']),
      ('telegram', 'Telegram', ['!quinn-tg:x']),
    ]) {
      addFakeSpace(client, '!sp-$bridge:x', name, children);
    }
    bridges
      ..contacts = [
        {..._contact('sal', 'Sal', _sal), 'mxid': '@gmessages_14045550142:x'},
        _contact('pat', 'Pat', _pat),
        _contact('dana', 'Dana', '+14045550199'),
      ]
      ..answers['imessage $_sal'] = _reaches('imessage', _sal)
      ..answers['imessage +14045550199'] = () => never.future;
    await pump(tester);
    await tester.enterText(toField, '404555');
    await tester.pump(const Duration(milliseconds: 600));
    for (var i = 0; i < 5; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
    const networkNames = {'iMessage', 'Google Messages', 'Telegram'};
    final logos = <String, double>{};
    for (final row in find.byType(NewChatPersonTile).evaluate()) {
      final person = (row.widget as NewChatPersonTile).person;
      for (final avatar
          in find
              .descendant(
                of: find.byWidget(row.widget),
                matching: find.byType(Avatar),
              )
              .evaluate()) {
        if (networkNames.contains((avatar.widget as Avatar).name)) {
          logos[person.name] = tester
              .getRect(find.byWidget(avatar.widget))
              .left;
        }
      }
    }
    expect(logos.keys, unorderedEquals(['Sal', 'Quinn', 'Pat']));
    expect(logos.values.toSet(), hasLength(1), reason: '$logos');
    // Dana: the spinner's square, where her logo will be.
    expect(tester.getRect(spinner).left, logos.values.first);
    await tester.pump(const Duration(seconds: 21));
    await tester.pumpAndSettle();
    // Dana's logo arrives where the spinner was.
    final dana = find.descendant(
      of: pill('+14045550199'),
      matching: find.byType(Avatar),
    );
    expect(tester.getRect(dana).left, logos.values.first);
  });

  testWidgets('the first row\'s avatar sits as far below the To field\'s '
      'line as each avatar sits below the one above', (tester) async {
    bridges.contacts = [
      _contact('sal', 'Sal', _sal),
      _contact('pat', 'Pat', _pat),
      _contact('dana', 'Dana', '+14045550199'),
    ];
    await pump(tester);
    await type(tester, '404 555');
    final line = tester.getRect(
      find.byKey(const ValueKey('compose-to-divider')),
    );
    final avatars = [
      for (final name in ['Dana', 'Pat', 'Sal'])
        tester.getRect(
          find
              .descendant(
                of: find.ancestor(
                  of: find.text(name),
                  matching: find.byType(ListTile),
                ),
                matching: find.byType(Avatar),
              )
              .first,
        ),
    ];
    final between = avatars[1].top - avatars[0].bottom;
    expect(avatars[2].top - avatars[1].bottom, between);
    expect(avatars[0].top - line.bottom, between);
  });

  testWidgets('a number no network reaches says so', (tester) async {
    await pump(tester);
    await type(tester, '(404) 555-0168');
    expect(
      bridges.resolved,
      unorderedEquals([
        'imessage $_typed',
        'gmessages $_typed',
        'telegram $_typed',
      ]),
    );
    expect(find.text('Not on your networks'), findsOneWidget);
    expect(find.text("Couldn't check"), findsNothing);
  });

  testWidgets('a network that fails, with none reaching the number, says '
      '"Couldn\'t check" with Try again, which asks it again', (tester) async {
    bridges.answers['imessage $_typed'] = () async =>
        _json(500, {'errcode': 'M_UNKNOWN', 'error': 'Internal error'});
    await pump(tester);
    await type(tester, '(404) 555-0168');
    expect(find.text("Couldn't check"), findsOneWidget);
    expect(find.text('Not on your networks'), findsNothing);
    bridges.answers['imessage $_typed'] = _reaches('imessage', _typed);
    await tester.tap(find.byKey(const ValueKey('network-retry-$_typed')));
    await tester.pumpAndSettle();
    expect(
      bridges.resolved.where((asked) => asked == 'imessage $_typed'),
      hasLength(2),
    );
    expect(find.text("Couldn't check"), findsNothing);
  });

  testWidgets('the pill starts on the network last talked on, and its menu '
      'lists the networks by recent activity, then the ones that do not '
      'reach them, faded', (tester) async {
    final handle = tester.ensureSemantics();
    addSalOnBoth();
    await pump(tester);
    await type(tester, '(404) 555-0142');
    expect(
      find.bySemanticsLabel('Network: Google Messages, change'),
      findsOneWidget,
    );
    await tester.tap(pill(_sal));
    await tester.pumpAndSettle();
    final items = find.byWidgetPredicate(
      (widget) =>
          widget is PopupMenuItem && '${widget.key}'.contains("'network-menu-"),
    );
    expect(
      [for (final item in tester.widgetList<PopupMenuItem>(items)) item.key],
      [
        const ValueKey('network-menu-!sal-gm:x'),
        const ValueKey('network-menu-!sal-im:x'),
        const ValueKey('network-menu-miss-telegram'),
      ],
    );
    expect(find.text('Not on Telegram'), findsOneWidget);
    expect(
      tester
          .widget<PopupMenuItem>(
            find.byKey(const ValueKey('network-menu-miss-telegram')),
          )
          .enabled,
      isFalse,
    );
    // Networks that reach Sal have no second line.
    expect(find.text('Google Messages'), findsOneWidget);
    expect(find.text('iMessage'), findsOneWidget);
    handle.dispose();
  });

  testWidgets('a tap on the row starts on the pill\'s network', (tester) async {
    addSalOnBoth(imessageNewer: true);
    await pump(tester);
    await type(tester, '(404) 555-0142');
    await tester.tap(find.text('Sal').first);
    await tester.pumpAndSettle();
    expect(chip(_sal), findsOneWidget);
    expect(composerHint(tester), 'iMessage');
  });

  testWidgets('a network picked in the menu starts the conversation there in '
      'one tap', (tester) async {
    addSalOnBoth(imessageNewer: true);
    await pump(tester);
    await type(tester, '(404) 555-0142');
    await tester.tap(pill(_sal));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('network-menu-!sal-gm:x')));
    await tester.pumpAndSettle();
    expect(chip(_sal), findsOneWidget);
    expect(composerHint(tester), 'Google Messages');
  });

  testWidgets('a network that failed is asked again from the menu', (
    tester,
  ) async {
    addSalOnBoth();
    bridges.answers['telegram $_sal'] = () async =>
        _json(500, {'errcode': 'M_UNKNOWN', 'error': 'flood wait'});
    await pump(tester);
    await type(tester, '(404) 555-0142');
    await tester.tap(pill(_sal));
    await tester.pumpAndSettle();
    expect(find.text("Couldn't check"), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('network-menu-miss-telegram')));
    await tester.pumpAndSettle();
    expect(
      bridges.resolved.where((asked) => asked == 'telegram $_sal'),
      hasLength(2),
    );
  });

  testWidgets('a merged contact starts on the network last talked on, not '
      'its saved default', (tester) async {
    addSalOnBoth();
    // The contact's default is iMessage; Google Messages is newer.
    setMergedContacts(client, {
      'c_sal': {
        'rooms': ['!sal-im:x', '!sal-gm:x'],
        'send_via': '!sal-im:x',
        'updated': 1,
      },
    });
    await pump(tester);
    await type(tester, 'sal');
    await tester.tap(find.text('Sal').first);
    await tester.pumpAndSettle();
    expect(composerHint(tester), 'Google Messages');
  });

  testWidgets('only the first three people with a number are asked about, '
      'and not for a search under three characters', (tester) async {
    bridges.contacts = [
      for (final (id, name) in [
        ('a', 'Ana'),
        ('b', 'Ben'),
        ('c', 'Cy'),
        ('d', 'Dee'),
      ])
        _contact(id, name, '+1404555010${'abcd'.indexOf(id)}'),
    ];
    await pump(tester);
    await type(tester, '40');
    expect(bridges.resolved, isEmpty);
    await type(tester, '404 555');
    expect(
      {for (final asked in bridges.resolved) asked.split(' ').last},
      {'+14045550100', '+14045550101', '+14045550102'},
    );
  });

  testWidgets('a number changed before typing pauses is never asked about, '
      'and an answer is reused', (tester) async {
    await pump(tester);
    await tester.enterText(toField, '(404) 555-0123');
    await tester.pump(const Duration(milliseconds: 200));
    await type(tester, '(404) 555-0168');
    expect(
      bridges.resolved.where((asked) => asked.endsWith('+14045550123')),
      isEmpty,
    );
    expect(bridges.resolved, hasLength(3));
    await type(tester, '(404) 555-016');
    await type(tester, '(404) 555-0168');
    expect(bridges.resolved, hasLength(3));
    // New Chat opened again within the ten minutes.
    await tester.pumpWidget(const SizedBox());
    await tester.pumpAndSettle();
    await pump(tester);
    await type(tester, '(404) 555-0168');
    expect(find.text('Not on your networks'), findsOneWidget);
    expect(bridges.resolved, hasLength(3));
  });

  testWidgets('someone only the address book knows is not asked about until '
      'picked', (tester) async {
    bridges.contacts = [];
    await pump(tester);
    final controller = tester.state<NewPrivateChatController>(
      find.byType(NewPrivateChat),
    );
    controller.sources
      ..phoneBook = const [
        PhoneBookEntry(name: 'Nora', phones: ['(404) 555-0123']),
      ]
      ..onChanged();
    await type(tester, 'nora');
    expect(find.text('Nora'), findsOneWidget);
    expect(bridges.resolved, isEmpty);
    await tester.tap(find.text('Nora'));
    await tester.pumpAndSettle();
    expect(bridges.resolved, contains('imessage +14045550123'));
  });

  testWidgets('a person whose chat the user left on a network is not asked '
      'about there as the user types', (tester) async {
    await LeftPortals.record(client, [
      const LeftPortal(
        roomId: '!old-imsg:x',
        bot: '@imessagebot:x',
        network: 'iMessage',
        ghost: '@imessage_old:x',
        identifiers: ['tel:$_typed'],
      ),
    ]);
    await pump(tester);
    await type(tester, '(404) 555-0168');
    expect(
      bridges.resolved,
      unorderedEquals(['gmessages $_typed', 'telegram $_typed']),
    );
    // Not asked is not "not on": Try again is the go-ahead.
    expect(find.text("Couldn't check"), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('network-retry-$_typed')));
    await tester.pumpAndSettle();
    expect(bridges.resolved, contains('imessage $_typed'));
  });

  group('send warning', () {
    final networkWarning = find.byKey(const ValueKey('send-warning-network'));
    final sendButton = find.byKey(const ValueKey('compose-send'));

    /// Sal's newest message is on iMessage, but the user texted Sal on
    /// Google Messages since, outside Seam, so New chat starts there.
    void addSalWroteOnImessage() {
      addSalOnBoth();
      final gm = client.getRoomById('!sal-gm:x')!;
      gm.lastEvent = Event(
        content: {'msgtype': 'm.text', 'body': 'Sent from my phone'},
        type: EventTypes.Message,
        eventId: r'$sent-from-phone',
        senderId: client.userID!,
        originServerTs: DateTime(2026, 12, 3, 11),
        room: gm,
      );
      setMergedContacts(client, {
        'c_sal': {
          'rooms': ['!sal-im:x', '!sal-gm:x'],
          'send_via': '!sal-im:x',
          'updated': 1,
        },
      });
    }

    /// Settles the send, which reads stored events off the test's clock.
    Future<void> settle(WidgetTester tester) async {
      for (var i = 0; i < 5; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)),
        );
        await tester.pump(const Duration(milliseconds: 100));
      }
    }

    Future<void> send(WidgetTester tester, String text) async {
      await tester.enterText(messageField, text);
      await tester.pump();
      await tester.tap(sendButton);
      await settle(tester);
    }

    testWidgets('the network Seam starts on by latest activity asks first', (
      tester,
    ) async {
      addSalWroteOnImessage();
      await pump(tester);
      await type(tester, 'sal');
      await tester.tap(find.text('Sal').first);
      await tester.pumpAndSettle();
      expect(composerHint(tester), 'Google Messages');
      await send(tester, 'Running late');
      expect(networkWarning, findsOneWidget);
      expect(delivery.sent, isEmpty);
      await tester.tap(find.byKey(const ValueKey('send-warning-switch')));
      await settle(tester);
      expect(delivery.sent, ['!sal-im:x: Running late']);
      // Past the wait before looking for merge suggestions again.
      await tester.pump(const Duration(seconds: 4));
    });

    testWidgets('a network picked in the pill is on purpose', (tester) async {
      addSalWroteOnImessage();
      await pump(tester);
      await type(tester, 'sal');
      await tester.tap(pill(_sal));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('network-menu-!sal-gm:x')));
      await tester.pumpAndSettle();
      expect(composerHint(tester), 'Google Messages');
      await send(tester, 'Running late');
      expect(networkWarning, findsNothing);
      expect(delivery.sent, ['!sal-gm:x: Running late']);
      await tester.pump(const Duration(seconds: 4));
    });
  });
}
