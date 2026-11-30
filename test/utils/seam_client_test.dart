// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

// ignore_for_file: depend_on_referenced_packages

import 'package:fluffychat/utils/seam_client.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:matrix/matrix.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  late SeamClient client;

  setUp(() async {
    sqfliteFfiInit();
    client = SeamClient(
      'seam client test',
      database: await MatrixSdkDatabase.init(
        'seam client test',
        database: await databaseFactoryFfi.openDatabase(':memory:'),
        sqfliteFactory: databaseFactoryFfi,
      ),
    );
  });

  Future<void> syncDirect(Map<String, Object?> content) => client.handleSync(
    SyncUpdate(
      nextBatch: 'b',
      accountData: [BasicEvent(type: 'm.direct', content: content)],
    ),
  );

  test('direct chats follow m.direct as syncs change it', () async {
    final room = Room(id: '!a:x', client: client);
    client.rooms.add(room);
    expect(client.directChats, isEmpty);
    expect(room.isDirectChat, isFalse);

    await syncDirect({
      '@ann:x': ['!a:x'],
      '@bob:x': ['!b:x', 7],
    });
    expect(client.directChats, {
      '@ann:x': ['!a:x'],
      '@bob:x': ['!b:x'],
    });
    expect(room.directChatMatrixID, '@ann:x');

    await syncDirect({
      '@bob:x': ['!b:x'],
    });
    expect(client.directChats.keys, ['@bob:x']);
    expect(room.isDirectChat, isFalse);

    await syncDirect({
      '@cy:x': ['!a:x'],
    });
    expect(room.directChatMatrixID, '@cy:x');
  });

  test('the same map comes back until m.direct changes', () async {
    await syncDirect({
      '@ann:x': ['!a:x'],
    });
    final first = client.directChats;
    expect(identical(client.directChats, first), isTrue);
    expect(() => first['@x:x'] = [], throwsUnsupportedError);
    await syncDirect({
      '@ann:x': ['!a:x', '!c:x'],
    });
    expect(identical(client.directChats, first), isFalse);
    expect(client.directChats['@ann:x'], ['!a:x', '!c:x']);
  });

  group('a presence that could not be fetched', () {
    late int requests;
    late http.Response Function() respond;

    setUp(() async {
      requests = 0;
      client = SeamClient(
        'seam client presence test',
        httpClient: MockClient((request) async {
          requests++;
          return respond();
        }),
        database: await MatrixSdkDatabase.init(
          'seam client presence test',
          database: await databaseFactoryFfi.openDatabase(
            ':memory:',
            // One of its own, which the next test does not see.
            options: OpenDatabaseOptions(singleInstance: false),
          ),
          sqfliteFactory: databaseFactoryFfi,
        ),
      );
      client.homeserver = Uri.parse('https://x');
      client.accessToken = 'token';
    });

    http.Response online() => http.Response('{"presence": "online"}', 200);

    Future<PresenceType> fetch() async =>
        (await client.fetchCurrentPresence('@a:x')).presence;

    for (final (name, fail) in <(String, http.Response Function())>[
      ('no connection', () => throw http.ClientException('offline')),
      ('a server error', () => http.Response('{}', 502)),
      (
        'a rate limit',
        () => http.Response('{"errcode": "M_LIMIT_EXCEEDED"}', 429),
      ),
    ]) {
      test('is asked for again after $name', () async {
        respond = fail;
        expect(await fetch(), PresenceType.offline);
        expect(await client.database.getPresence('@a:x'), isNull);
        respond = online;
        expect(await fetch(), PresenceType.online);
        expect(await fetch(), PresenceType.online);
        expect(requests, 2);
      });
    }

    test('is not asked for again when the server refused', () async {
      respond = () => http.Response('{"errcode": "M_FORBIDDEN"}', 403);
      expect(await fetch(), PresenceType.offline);
      expect(await fetch(), PresenceType.offline);
      expect(requests, 1);
    });

    test('does not replace what a sync brought meanwhile', () async {
      late Future<void> sync;
      respond = () {
        sync = client.handleSync(
          SyncUpdate(
            nextBatch: 'b',
            presence: [
              Presence.fromJson({
                'type': 'm.presence',
                'sender': '@a:x',
                'content': {'presence': 'unavailable'},
              }),
            ],
          ),
        );
        return online();
      };
      await fetch();
      await sync;
      expect(await fetch(), PresenceType.unavailable);
    });

    test('is not asked for when only what is known is wanted', () async {
      respond = online;
      await client.fetchCurrentPresence('@a:x', fetchOnlyFromCached: true);
      expect(requests, 0);
      expect(await fetch(), PresenceType.online);
    });
  });
}
