// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

// ignore_for_file: implementation_imports

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:fluffychat/config/setting_keys.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pages/new_private_chat/new_private_chat.dart';
import 'package:fluffychat/pages/new_private_chat/new_private_chat_view.dart';
import 'package:fluffychat/utils/merged_contacts/person_photo.dart';
import 'package:fluffychat/utils/merged_contacts/phone_number.dart';
import 'package:fluffychat/utils/message_effects.dart';
import 'package:fluffychat/utils/new_chat/new_chat_people.dart';
import 'package:fluffychat/utils/new_chat/new_chat_search.dart';
import 'package:fluffychat/utils/new_chat/new_group.dart';
import 'package:fluffychat/widgets/avatar.dart';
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

/// Sal's number, as the bridges and the address book give it.
const _number = '+12245586820';

/// The ghost of Grayson's Google Messages chat with Sal, and the one the
/// bridge's contact list names for Sal: Google Messages knows Sal by two
/// participant IDs (2496 in the chat, 1710 in the contacts).
const _chatGhost = '@gmessages_4.2496:x';
const _contactGhost = '@gmessages_4.1710:x';

http.Response _json(int status, Object body) => http.Response(
  jsonEncode(body),
  status,
  headers: {'content-type': 'application/json'},
);

/// The bridge proxy as Grayson's account answered on 2026-12-03: Google
/// Messages lists Sal under the contact list's participant, with the
/// number as Google Messages stores it (no country code) and no chat;
/// iMessage reaches the number.
class _Bridges {
  final List<String> resolved = [];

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
    switch (endpoint) {
      case 'whoami':
        return _json(200, {
          'network': {
            'displayname': bridge == 'imessage'
                ? 'iMessage'
                : 'Google Messages',
            'network_id': bridge,
          },
          'bridge_bot': '@${bridge}bot:x',
          'logins': [
            {'id': 'login-$bridge', 'space_room': '!sp-$bridge:x'},
          ],
        });
      case 'capabilities':
        return _json(200, {
          'resolve_identifier': {'create_dm': true, 'lookup_phone': true},
        });
      case 'contacts':
        return bridge == 'gmessages'
            ? _json(200, {
                'contacts': [
                  {
                    'id': '4.1710',
                    'name': 'Sal',
                    'identifiers': ['tel:2245586820'],
                    'mxid': _contactGhost,
                  },
                ],
              })
            : _json(404, {'errcode': 'M_UNRECOGNIZED'});
    }
    if (endpoint.startsWith('resolve_identifier/')) {
      final number = endpoint.substring('resolve_identifier/'.length);
      resolved.add('$bridge $number');
      if (bridge == 'imessage' && number == _number) {
        return _json(200, {
          'id': 'tel:$_number',
          'mxid': '@imessage_tel=3a$_number:x',
        });
      }
      return _json(404, {'errcode': 'M_NOT_FOUND'});
    }
    return _json(404, {'errcode': 'M_UNRECOGNIZED'});
  }
}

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

/// "why do i see sal listed 3 different times on same platform?": his
/// Google Messages chat with Sal, Sal from the bridge's contact list and
/// Sal from the address book are one person, one row.
void main() {
  late FakeChatListClient client;
  late _Bridges bridges;

  setUp(() async {
    client = await setUpFakeChatList('new chat dedupe test');
    bridges = _Bridges();
    client
      ..homeserver = Uri.parse('https://hs.example')
      ..accessToken = 'token'
      ..httpClient = MockClient(bridges.handle);
    final chat = addFakeChat(
      client,
      '!sal-gm:x',
      'Sal',
      partner: _chatGhost,
      lastMessageTime: DateTime(2026, 12, 2, 18),
    );
    addFakeBridge(chat, bot: '@gmessagesbot:x', network: 'Google Messages');
    addFakeSpace(client, '!sp-gmessages:x', 'Google Messages', [chat.id]);
    addFakeSpace(client, '!sp-imessage:x', 'iMessage', const []);
    // The bridge publishes the chat ghost's number on its profile, as
    // com.beeper.bridge.identifiers, which Seam keeps for a week.
    await AppSettings.store.setString(
      'chat.fluffy.merged_contacts.profile.$_chatGhost',
      jsonEncode({
        'fetched': DateTime.now().millisecondsSinceEpoch,
        'value': ['tel:$_number'],
      }),
    );
  });

  tearDown(() => tearDownFakeChatList(client));

  Future<NewPrivateChatController> pump(WidgetTester tester) async {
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
    final controller = tester.state<NewPrivateChatController>(
      find.byType(NewPrivateChat),
    );
    // The address book, written as the phone writes it.
    controller.sources
      ..phoneBook = const [
        PhoneBookEntry(name: 'Sal', phones: ['(224) 558-6820']),
      ]
      ..onChanged();
    return controller;
  }

  final toField = find.byKey(const ValueKey('compose-to'));

  Future<void> type(WidgetTester tester, String text) async {
    await tester.enterText(toField, text);
    await tester.pump(const Duration(milliseconds: 600));
    await tester.pumpAndSettle();
  }

  List<NewChatPerson> rows(WidgetTester tester) => [
    for (final tile in tester.widgetList<NewChatPersonTile>(
      find.byType(NewChatPersonTile),
    ))
      tile.person,
  ];

  testWidgets('Sal\'s chat, contact list entry and address book entry are '
      'one row, with the number, on both networks, opening the chat', (
    tester,
  ) async {
    final handle = tester.ensureSemantics();
    final controller = await pump(tester);
    await type(tester, 'sal');
    expect(rows(tester).map((person) => person.name), ['Sal']);
    final sal = rows(tester).single;
    expect((sal.chat as ExistingChat?)?.room.id, '!sal-gm:x');
    expect(sal.phones, [_number]);
    expect(sal.inPhoneBook, isTrue);
    // The number under the name, as the other rows show theirs.
    expect(
      find.descendant(
        of: find.byType(NewChatPersonTile),
        matching: find.text(formatPhoneForDisplay(_number)),
      ),
      findsOneWidget,
    );
    // Asked about as he typed: iMessage reaches the number too.
    expect(bridges.resolved, contains('imessage $_number'));
    expect(
      find.bySemanticsLabel('Network: Google Messages, change'),
      findsOneWidget,
    );
    await tester.tap(find.text('Sal'));
    await tester.pumpAndSettle();
    expect(controller.conversation?.room.id, '!sal-gm:x');
    expect(controller.selectedNetwork?.room?.id, '!sal-gm:x');
    handle.dispose();
  });

  group('Sal\'s picture', () {
    late Directory photos;
    final photo = Uint8List.fromList(List.generate(40, (i) => i * 3));

    setUp(() {
      photos = Directory.systemTemp.createTempSync('address_book_photos');
      AddressBookPhotos.debugDirectory = photos;
      AddressBookPhotos.debugReset();
    });

    tearDown(() {
      AddressBookPhotos.debugDirectory = null;
      AddressBookPhotos.debugReset();
      photos.deleteSync(recursive: true);
    });

    Avatar salAvatar(WidgetTester tester) => tester.widget<Avatar>(
      find
          .descendant(
            of: find.byType(NewChatPersonTile),
            matching: find.byType(Avatar),
          )
          .first,
    );

    testWidgets('is his address book photo when he has one', (tester) async {
      await tester.runAsync(() => AddressBookPhotos.keep({_number: photo}));
      await pump(tester);
      await type(tester, 'sal');
      expect(salAvatar(tester).photo, photo);
    });

    testWidgets('else none from the device: the network\'s, or initials', (
      tester,
    ) async {
      await pump(tester);
      await type(tester, 'sal');
      expect(salAvatar(tester).photo, isNull);
    });
  });
}
