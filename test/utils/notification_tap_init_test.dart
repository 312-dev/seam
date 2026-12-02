// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

// ignore_for_file: depend_on_referenced_packages

import 'dart:io';

import 'package:fluffychat/utils/init_with_restore.dart';
import 'package:fluffychat/utils/matrix_sdk_extensions/flutter_matrix_dart_sdk_database/builder.dart';
import 'package:fluffychat/utils/notification_background_handler.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:matrix/matrix.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:sqlite3/sqlite3.dart' as sqlite;

class _MemoryBackups implements SessionBackupStorage {
  final values = <String, String>{};

  @override
  Future<String?> read(String key) async => values[key];

  @override
  Future<void> write(String key, String value) async => values[key] = value;

  @override
  Future<void> delete(String key) async => values.remove(key);
}

/// A notification action while the app is not running starts its own client
/// on the database the app's isolate uses. When the app is starting at the
/// same moment the file is busy, the SDK ends the failed init by clearing
/// the session, and the action must still find the account in the database.
void main() {
  late Directory folder;
  late String path;
  final open = <Database>[];

  setUp(() {
    folder = Directory.systemTemp.createTempSync('seam_tap_init');
    path = '${folder.path}/db.sqlite';
  });
  tearDown(() async {
    for (final db in open) {
      await db.close();
    }
    open.clear();
    try {
      folder.deleteSync(recursive: true);
    } catch (_) {}
  });

  Future<Client> client({Duration? busyTimeout}) async {
    final db = await openSeamDatabase(
      databaseFactoryFfi,
      path,
      seamDatabaseOptions(
        singleInstance: false,
        busyTimeout: busyTimeout ?? databaseBusyTimeout,
      ),
    );
    open.add(db);
    return Client(
      'Tap Test',
      httpClient: FakeMatrixApi(),
      database: await MatrixSdkDatabase.init(
        'Tap Test',
        database: db,
        sqfliteFactory: databaseFactoryFfi,
      ),
    );
  }

  test('a failed init in the notification isolate restores the session from '
      'the backup and the shared database keeps it', () async {
    // The app's isolate signed in earlier and made its backup.
    final app = await client();
    await app.database.storeClient(
      homeserverUrl: 'https://fakeserver.notexisting',
      token: 'access-token',
      tokenExpiresAt: DateTime.now().add(const Duration(minutes: 5)),
      refreshToken: 'the-refresh-token',
      userId: '@test:fakeServer.notExisting',
      deviceId: 'ABCD1234',
      deviceName: 'Tap Test',
      prevBatch: null,
      olmAccount: null,
    );
    final backups = _MemoryBackups();
    await writeSessionBackup(
      'Tap Test',
      await app.database.getClient('Tap Test'),
      storage: backups,
    );
    expect(backups.values, isNotEmpty);
    await app.database.close();
    open.removeAt(0);

    // The notification isolate's client has no busy timeout wait to spare
    // (zero), the file is busy for its first statements, and the other
    // isolate is done by the time the SDK clears the session.
    final tap = await client(busyTimeout: Duration.zero);
    final holder = sqlite.sqlite3.open(path)
      ..execute('PRAGMA busy_timeout = 5000')
      ..execute('BEGIN EXCLUSIVE');
    var released = false;
    tap.onLoginStateChanged.stream.listen(
      (_) {},
      onError: (_) {
        if (released) return;
        released = true;
        holder.execute('ROLLBACK');
        holder.close();
      },
    );
    final notifications = <String>[];
    await initClientForNotificationTap(
      tap,
      storage: backups,
      notify: (title, body) async => notifications.add(title),
    );
    if (!released) holder.close();

    expect(tap.isLogged(), isTrue, reason: 'restored, not cleared');
    expect(notifications, hasLength(1), reason: 'the user is told');

    // What the app's isolate finds in the shared database afterwards.
    final next = await client();
    await next.init();
    expect(next.isLogged(), isTrue, reason: 'the database still has it');
    final stored = await next.database.getClient('Tap Test');
    expect(stored?['refresh_token'], 'the-refresh-token');
  });
}
