// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

// ignore_for_file: depend_on_referenced_packages

import 'dart:convert';
import 'dart:io';

import 'package:fluffychat/utils/session_refresh_lock.dart';
import 'package:fluffychat/utils/session_token_refresh.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:matrix/matrix.dart';
import 'package:matrix/msc_extensions/msc_unpublished_custom_refresh_token_lifetime/msc_unpublished_custom_refresh_token_lifetime.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

const _homeserver = 'https://hs.example.org';
const _roomId = '!room:example.org';
const _eventId = r'$event';

void main() {
  final now = DateTime(2026, 11, 28, 12);
  late Directory lockDirectory;
  late List<String> requests;
  late bool r1Used;
  late Client client;

  /// A homeserver whose access token `old` has expired: it answers every
  /// request carrying that token with 401, as Synapse does, and takes the
  /// refresh token `r1` once.
  Future<http.Response> server(http.Request request) async {
    requests.add('${request.method} ${request.url.path}');
    if (request.url.path.endsWith('/refresh')) {
      final token = (jsonDecode(request.body) as Map)['refresh_token'];
      if (token != 'r1' || r1Used) {
        return http.Response(
          jsonEncode({'errcode': 'M_UNKNOWN_TOKEN', 'error': 'used'}),
          401,
        );
      }
      r1Used = true;
      return http.Response(
        jsonEncode({
          'access_token': 'new',
          'refresh_token': 'r2',
          'expires_in_ms': 300000,
        }),
        200,
      );
    }
    if (request.headers['authorization'] != 'Bearer new') {
      return http.Response(
        jsonEncode({
          'errcode': 'M_UNKNOWN_TOKEN',
          'error': 'Access token has expired',
          'soft_logout': false,
        }),
        401,
      );
    }
    return http.Response(
      jsonEncode({
        'type': 'm.room.message',
        'event_id': _eventId,
        'sender': '@a:example.org',
        'room_id': _roomId,
        'origin_server_ts': 1,
        'content': {'msgtype': 'm.text', 'body': 'hi'},
      }),
      200,
    );
  }

  Future<void> storeSession({
    DateTime? expiresAt,
    String refresh = 'r1',
    String? oidcClientId,
  }) => client.database.storeClient(
    homeserverUrl: _homeserver,
    token: 'old',
    tokenExpiresAt: expiresAt,
    refreshToken: refresh,
    userId: '@gray:example.org',
    deviceId: 'DEVICE',
    deviceName: 'Seam',
    prevBatch: 's42',
    olmAccount: 'olm-account',
    oidcClientId: oidcClientId,
  );

  setUp(() async {
    sqfliteFfiInit();
    requests = [];
    r1Used = false;
    lockDirectory = Directory.systemTemp.createTempSync('refresh_lock');
    client = Client(
      'refresh test',
      httpClient: MockClient(server),
      database: await MatrixSdkDatabase.init(
        'refresh test',
        database: await databaseFactoryFfi.openDatabase(
          inMemoryDatabasePath,
          options: OpenDatabaseOptions(singleInstance: false),
        ),
        sqfliteFactory: databaseFactoryFfi,
      ),
    );
  });

  tearDown(() => lockDirectory.deleteSync(recursive: true));

  Future<StoredTokenRefresh> refresh({TokenRefresher? refresher}) =>
      refreshExpiredStoredToken(
        client,
        now: () => now,
        lockDirectory: lockDirectory,
        refresher: refresher ?? _serverRefresher,
      );

  group('the stored access token', () {
    test(
      'is refreshed when expired, and the push then gets its event',
      () async {
        await storeSession(expiresAt: now.subtract(const Duration(minutes: 3)));

        expect(await refresh(), StoredTokenRefresh.refreshed);

        final stored = (await client.database.getClient(client.clientName))!;
        expect(stored['token'], 'new');
        expect(stored['refresh_token'], 'r2');
        expect(
          stored['token_expires_at'],
          '${now.add(const Duration(minutes: 5)).millisecondsSinceEpoch}',
        );
        // What the app keeps in the same record is not touched.
        expect(stored['prev_batch'], 's42');
        expect(stored['olm_account'], 'olm-account');
        expect(stored['device_id'], 'DEVICE');

        // What getEventByPushNotification does next: the stored token.
        client.accessToken = stored['token'] as String;
        final event = await client.getOneRoomEvent(_roomId, _eventId);
        expect(event.eventId, _eventId);
      },
    );

    test('of an OIDC account is refreshed with its OIDC client', () async {
      await storeSession(
        expiresAt: now.subtract(const Duration(minutes: 3)),
        oidcClientId: 'client-1',
      );
      String? usedClient;

      final result = await refresh(
        refresher: (client, oidcClientId, refreshToken) async {
          usedClient = oidcClientId;
          return (
            accessToken: 'oidc-new',
            refreshToken: 'oidc-r2',
            expiresIn: const Duration(minutes: 5),
          );
        },
      );

      expect(result, StoredTokenRefresh.refreshed);
      expect(usedClient, 'client-1');
      final stored = (await client.database.getClient(client.clientName))!;
      expect(stored['token'], 'oidc-new');
      expect(stored['refresh_token'], 'oidc-r2');
      expect(stored['oidc_client_id'], 'client-1');
    });

    test('is a 401 for the push when it is not refreshed', () async {
      await storeSession(expiresAt: now.subtract(const Duration(minutes: 3)));
      client
        ..homeserver = Uri.parse(_homeserver)
        ..accessToken = 'old';
      await expectLater(
        client.getOneRoomEvent(_roomId, _eventId),
        throwsA(
          isA<MatrixException>().having(
            (e) => e.error,
            'error',
            MatrixError.M_UNKNOWN_TOKEN,
          ),
        ),
      );
    });

    test('is left alone while good', () async {
      await storeSession(expiresAt: now.add(const Duration(minutes: 4)));
      expect(await refresh(), StoredTokenRefresh.notNeeded);
      expect(requests, isEmpty);
    });

    test('is refreshed when about to expire', () async {
      await storeSession(expiresAt: now.add(const Duration(seconds: 30)));
      expect(await refresh(), StoredTokenRefresh.refreshed);
    });

    test('is left alone when it never expires', () async {
      await storeSession();
      expect(await refresh(), StoredTokenRefresh.notNeeded);
      expect(requests, isEmpty);
    });

    test('is left alone when there is no session', () async {
      expect(await refresh(), StoredTokenRefresh.notNeeded);
    });
  });

  group('two refreshers at once', () {
    test(
      'make one refresh, the second taking the first one\'s result',
      () async {
        await storeSession(expiresAt: now.subtract(const Duration(minutes: 3)));

        final results = await Future.wait([refresh(), refresh()]);

        expect(
          results,
          unorderedEquals([
            StoredTokenRefresh.refreshed,
            StoredTokenRefresh.adopted,
          ]),
        );
        expect(requests.where((r) => r.endsWith('/refresh')), hasLength(1));
        final stored = (await client.database.getClient(client.clientName))!;
        expect(stored['refresh_token'], 'r2');
      },
    );

    test(
      'would use the single-use refresh token twice without the lock',
      () async {
        await storeSession(expiresAt: now.subtract(const Duration(minutes: 3)));
        // Both read the stored tokens before either has refreshed.
        final results = await Future.wait([
          _unlockedRefresh(client, now),
          _unlockedRefresh(client, now),
        ]);
        expect(requests.where((r) => r.endsWith('/refresh')), hasLength(2));
        expect(results, contains(StoredTokenRefresh.failed));
      },
    );
  });

  group('a refresh the server refuses', () {
    test('does not log the session out', () async {
      await storeSession(expiresAt: now.subtract(const Duration(minutes: 3)));
      final states = <LoginState>[];
      client.onLoginStateChanged.stream.listen(states.add);

      final result = await refresh(
        refresher: (client, oidc, token) async =>
            throw MatrixException.fromJson({
              'errcode': 'M_UNKNOWN_TOKEN',
              'error': 'invalid_grant',
            }),
      );
      await Future<void>.delayed(Duration.zero);

      expect(result, StoredTokenRefresh.failed);
      expect(states, isEmpty);
      final stored = (await client.database.getClient(client.clientName))!;
      expect(stored['token'], 'old');
      expect(stored['refresh_token'], 'r1');
      expect(stored['olm_account'], 'olm-account');
    });

    test('is not thrown at the push either', () async {
      await storeSession(expiresAt: now.subtract(const Duration(minutes: 3)));
      expect(
        await refresh(refresher: (_, _, _) async => throw Exception('offline')),
        StoredTokenRefresh.failed,
      );
    });

    test('is not retried with a refresh token that is gone', () async {
      await storeSession(
        expiresAt: now.subtract(const Duration(minutes: 3)),
        refresh: 'spent',
      );
      expect(await refresh(), StoredTokenRefresh.failed);
      expect(requests.where((r) => r.endsWith('/refresh')), hasLength(1));
    });
  });

  group('the lock', () {
    test('holds one holder at a time', () async {
      final order = <String>[];
      Future<void> holder(String name) => SessionRefreshLock.run(() async {
        order.add('$name in');
        await Future<void>.delayed(const Duration(milliseconds: 80));
        order.add('$name out');
      }, directory: lockDirectory);

      await Future.wait([holder('a'), holder('b'), holder('c')]);

      expect(order, hasLength(6));
      for (var i = 0; i < 6; i += 2) {
        expect(order[i].endsWith('in'), isTrue);
        expect(order[i + 1], '${order[i][0]} out');
      }
    });

    test('is released when the work throws', () async {
      await expectLater(
        SessionRefreshLock.run<void>(
          () async => throw StateError('x'),
          directory: lockDirectory,
        ),
        throwsStateError,
      );
      expect(
        await SessionRefreshLock.run(() async => 1, directory: lockDirectory),
        1,
      );
    });

    test('is taken over from a holder that is long gone', () async {
      final left = File('${lockDirectory.path}/session-refresh.lock.d')
        ..createSync()
        ..setLastModifiedSync(
          DateTime.now().subtract(const Duration(minutes: 5)),
        );
      expect(left.existsSync(), isTrue);
      expect(
        await SessionRefreshLock.run(
          () async => 'ran',
          directory: lockDirectory,
          wait: const Duration(seconds: 2),
        ),
        'ran',
      );
    });

    test('lets the work go on when the wait runs out', () async {
      File('${lockDirectory.path}/session-refresh.lock.d').createSync();
      expect(
        await SessionRefreshLock.run(
          () async => 'ran',
          directory: lockDirectory,
          wait: const Duration(milliseconds: 150),
        ),
        'ran',
      );
      // The held lock is not the waiter's to remove.
      expect(
        File('${lockDirectory.path}/session-refresh.lock.d').existsSync(),
        isTrue,
      );
    });
  });
}

Future<RefreshedTokens> _serverRefresher(
  Client client,
  String? oidcClientId,
  String refreshToken,
) async {
  client.homeserver ??= Uri.parse(_homeserver);
  final response = await client.refreshWithCustomRefreshTokenLifetime(
    refreshToken,
  );
  return (
    accessToken: response.accessToken,
    refreshToken: response.refreshToken,
    expiresIn: Duration(milliseconds: response.expiresInMs!),
  );
}

/// The refresh without the lock and without reading the tokens again.
Future<StoredTokenRefresh> _unlockedRefresh(Client client, DateTime now) async {
  final stored = (await client.database.getClient(client.clientName))!;
  client.homeserver ??= Uri.parse(_homeserver);
  try {
    final tokens = await _serverRefresher(
      client,
      null,
      stored['refresh_token'] as String,
    );
    await client.database.storeClient(
      homeserverUrl: _homeserver,
      token: tokens.accessToken,
      refreshToken: tokens.refreshToken,
      userId: stored['user_id'] as String,
    );
    return StoredTokenRefresh.refreshed;
  } on MatrixException {
    return StoredTokenRefresh.failed;
  }
}
