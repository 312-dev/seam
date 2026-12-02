// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

// ignore_for_file: depend_on_referenced_packages

import 'dart:async';
import 'dart:convert';

import 'package:fluffychat/utils/bridge_provisioning.dart';
import 'package:fluffychat/utils/new_chat/bridge_directory.dart';
import 'package:fluffychat/utils/new_chat/new_chat_search.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

http.Response _json(Object body) => http.Response(
  jsonEncode(body),
  200,
  headers: {'content-type': 'application/json'},
);

Map<String, Object?> _whoami(String name, String displayName) => {
  'network': {'network_id': name, 'displayname': displayName},
  'logins': [
    {'id': 'login-$name'},
  ],
};

/// New chat's bridge contacts with one bridge slower than another, as
/// Google Messages was (1.48 s) while Xbox had answered.
void main() {
  /// Google Messages answers its contact list once this completes; Xbox
  /// answers at once.
  late Completer<void> gmessagesAnswers;

  BridgeDirectory directory() => BridgeDirectory(
    BridgeProvisioning(
      httpClient: MockClient((request) async {
        final segments = request.url.pathSegments;
        final bridge = segments[segments.indexOf('net.graysons.bridge') + 1];
        switch ((bridge, segments.last)) {
          case ('gmessages', 'whoami'):
            return _json(_whoami('gmessages', 'Google Messages'));
          case ('xbox', 'whoami'):
            return _json(_whoami('xbox', 'Xbox'));
          case ('gmessages', 'contacts'):
            await gmessagesAnswers.future;
            return _json({
              'contacts': [
                {'id': 'g1', 'name': 'Aaron Rivera', 'mxid': '@gmessages_g1:x'},
              ],
            });
          case ('xbox', 'contacts'):
            return _json({
              'contacts': [
                {'id': 'x1', 'name': 'Zed Runner', 'mxid': '@xbox_x1:x'},
              ],
            });
        }
        return http.Response('{"errcode":"M_UNRECOGNIZED"}', 404);
      }),
      homeserver: Uri.parse('https://matrix.example.com'),
      accessToken: 'token',
      userId: '@me:example.com',
      bridgeNames: const ['gmessages', 'xbox'],
    ),
  );

  setUp(() => gmessagesAnswers = Completer());

  test(
    'a bridge\'s contacts show while a slower bridge still answers',
    () async {
      final sources = NewChatSources(onChanged: () {});
      addTearDown(sources.dispose);
      sources.loadBridges(directory());
      await pumpEventQueue();
      expect(
        [for (final c in sources.bridgeContacts) c.user.name],
        ['Zed Runner'],
      );
      gmessagesAnswers.complete();
      await pumpEventQueue();
      expect(
        [for (final c in sources.bridgeContacts) c.user.name],
        ['Zed Runner', 'Aaron Rivera'],
      );
    },
  );

  test('the rows already shown stay where they are when a slower bridge\'s '
      'contacts arrive', () async {
    final sources = NewChatSources(onChanged: () {});
    addTearDown(sources.dispose);
    sources.loadBridges(directory());
    await pumpEventQueue();
    List<String> rows() => [
      for (final p in sources.people('r', const [])) p.name,
    ];
    expect(rows(), ['Zed Runner']);
    gmessagesAnswers.complete();
    await pumpEventQueue();
    // Aaron sorts first, but Zed was there first: Aaron goes below.
    expect(rows(), ['Zed Runner', 'Aaron Rivera']);
  });
}
