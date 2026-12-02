// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:fluffychat/utils/init_with_restore.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:matrix/matrix.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

/// A client on its own in-memory database, not yet signed in.
Future<Client> _client() async => Client(
  'Restore Test',
  httpClient: FakeMatrixApi(),
  database: await MatrixSdkDatabase.init(
    'Restore Test',
    database: await databaseFactoryFfi.openDatabase(
      inMemoryDatabasePath,
      options: OpenDatabaseOptions(singleInstance: false),
    ),
    sqfliteFactory: databaseFactoryFfi,
  ),
);

/// A session as the app stores it, with the access token expired as it is
/// five minutes after it was issued.
Future<Map<String, dynamic>> _storedSession() async {
  final client = await _client();
  await client.database.storeClient(
    homeserverUrl: 'https://fakeserver.notexisting',
    token: 'old-access-token',
    tokenExpiresAt: DateTime.now().subtract(const Duration(minutes: 1)),
    refreshToken: 'the-refresh-token',
    userId: '@test:fakeServer.notExisting',
    deviceId: 'ABCD1234',
    deviceName: 'Restore Test',
    prevBatch: null,
    olmAccount: null,
    oidcClientId: 'client-1',
  );
  return (await client.database.getClient('Restore Test'))!;
}

void main() {
  test('a session restored after its access token expired can refresh it, '
      'as the original could', () async {
    final stored = await _storedSession();
    final backup = sessionBackupFromStored(stored)!;

    // The database lost the session: a client with an empty one restores.
    final restored = await _client();
    await restored.restoreSession(backup);
    expect(restored.isLogged(), isTrue);

    await restored.refreshAccessToken();
    expect(restored.accessToken, isNot('old-access-token'));
    final after = await restored.database.getClient('Restore Test');
    expect(after?['refresh_token'], isNotNull);
  });

  test('the backup keeps the refresh token, the expiry and the OIDC client '
      'through its JSON', () async {
    final backup = sessionBackupFromStored(await _storedSession())!;
    final again = SessionBackup.fromJsonString(backup.toString());
    expect(again.refreshToken, 'the-refresh-token');
    expect(again.oidcClientId, 'client-1');
    expect(again.tokenExpiresAt, isNotNull);
  });

  test('a backup written before the refresh token was kept still restores', () {
    final old = SessionBackup.fromJson({
      'olm_account': null,
      'access_token': 't',
      'user_id': '@a:b',
      'homeserver': 'https://b',
      'device_id': 'D',
    });
    expect(old.refreshToken, isNull);
  });
}
