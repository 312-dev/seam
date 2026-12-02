// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

// ignore_for_file: depend_on_referenced_packages, implementation_imports

import 'dart:async';
import 'dart:io';

import 'package:fluffychat/utils/matrix_sdk_extensions/flutter_matrix_dart_sdk_database/builder.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:matrix/matrix.dart';
import 'package:matrix/src/utils/client_init_exception.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:sqlite3/sqlite3.dart' as sqlite;

/// Two isolates of the app opening the one database file at once: each has
/// its own connection, one of them keeps the file busy for a moment, and
/// SQLite answers "database is locked" (code 5) to the other once it has
/// waited as long as its busy timeout. The one that holds the file is a plain
/// sqlite3 connection in the test's own isolate: sqflite_common_ffi serves
/// every database of an isolate from one helper isolate, where a statement
/// waiting for the lock would also hold up the one that releases it.
/// Another connection to the file that keeps it locked until it is released.
sqlite.Database _hold(String path) {
  final holder = sqlite.sqlite3.open(path)
    // The test's own connections may still be settling.
    ..execute('PRAGMA busy_timeout = 5000')
    ..execute('BEGIN EXCLUSIVE');
  return holder;
}

void main() {
  late Directory folder;
  late String path;
  final open = <Database>[];

  setUp(() {
    folder = Directory.systemTemp.createTempSync('seam_init_lock');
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

  Future<Database> connect({Duration? busyTimeout}) async {
    final db = await openSeamDatabase(
      databaseFactoryFfi,
      path,
      seamDatabaseOptions(
        singleInstance: false,
        busyTimeout: busyTimeout ?? databaseBusyTimeout,
      ),
    );
    open.add(db);
    return db;
  }

  Future<Client> client(Database db) async => Client(
    'Lock Test',
    httpClient: FakeMatrixApi(),
    database: await MatrixSdkDatabase.init(
      'Lock Test',
      database: db,
      sqfliteFactory: databaseFactoryFfi,
    ),
  );

  /// Ends a client's sync loop and closes its connection. The loop writes in
  /// transactions of its own, and sqflite_common_ffi answers every database
  /// of this isolate from one helper isolate: a statement of another
  /// connection that waits there for the loop's transaction keeps the loop's
  /// next statement from ever running, and the wait lasts the whole busy
  /// timeout. Production has one connection per isolate.
  Future<void> stop(Client client) async {
    await client.abortSync();
    await client.database.close();
  }

  Future<void> signIn() async {
    final first = await client(await connect());
    await first.init(
      newHomeserver: Uri.parse('https://fakeserver.notexisting'),
      newDeviceID: 'ABCD1234',
      newDeviceName: 'Lock Test',
      newToken: '1234',
      newUserID: '@test:fakeServer.notExisting',
    );
    expect(first.isLogged(), isTrue);
    await stop(first);
    open.removeAt(0);
  }

  /// The other isolate keeps the file locked for [holdMs] while this client
  /// initialises. Returns whether init failed, whether the session was
  /// cleared, and whether the next start still finds the account.
  Future<({bool failed, bool cleared, bool signedIn})> overlap(
    int holdMs, {
    Duration? busyTimeout,
  }) async {
    await signIn();
    final second = await client(await connect(busyTimeout: busyTimeout));
    final cleared = <SessionClearReason>[];
    second.onSessionCleared.stream.listen(cleared.add);
    final holder = _hold(path);
    Timer(Duration(milliseconds: holdMs), () {
      holder.execute('ROLLBACK');
      holder.close();
    });
    var failed = false;
    try {
      await second.init();
    } catch (_) {
      failed = true;
    }
    await Future<void>.delayed(Duration(milliseconds: holdMs + 100));
    await stop(second);
    open.removeWhere((db) => !db.isOpen);
    final next = await client(await connect());
    await next.init();
    return (
      failed: failed,
      cleared: cleared.contains(SessionClearReason.initFailed),
      signedIn: next.isLogged(),
    );
  }

  test('with no busy timeout an overlap of a moment fails the init and '
      'clears the session', () async {
    final r = await overlap(20, busyTimeout: Duration.zero);
    expect(r.failed, isTrue);
    expect(r.cleared, isTrue, reason: 'the SDK ends a failed init this way');
  });

  test('with no busy timeout an init that fails while the file is busy '
      'and clears the session after the other connection let go leaves the '
      'next start signed out', () async {
    await signIn();
    final second = await client(await connect(busyTimeout: Duration.zero));
    final holder = _hold(path);
    var released = false;
    // The SDK reports the failure just before it clears the session: the
    // other isolate is done by then, as it is when the overlap was short.
    second.onLoginStateChanged.stream.listen(
      (_) {},
      onError: (_) {
        if (released) return;
        released = true;
        holder.execute('ROLLBACK');
        holder.close();
      },
    );
    await expectLater(second.init(), throwsA(isA<ClientInitException>()));
    await Future<void>.delayed(const Duration(milliseconds: 200));
    await stop(second);
    final next = await client(await connect());
    await next.init();
    expect(next.isLogged(), isFalse, reason: 'the account was cleared');
  });

  for (final holdMs in [1, 6, 20, 100]) {
    test('the busy timeout makes a ${holdMs}ms overlap wait instead of '
        'failing', () async {
      final r = await overlap(holdMs);
      expect(r.failed, isFalse);
      expect(r.cleared, isFalse);
      expect(r.signedIn, isTrue);
    });
  }

  test(
    'a database that is only busy is not deleted to open it again',
    () async {
      await signIn();
      final holder = await connect(busyTimeout: Duration.zero);
      await holder.execute('BEGIN EXCLUSIVE');
      final deleted = <String>[];
      Object? failure;
      try {
        open.add(
          await openSeamDatabase(
            databaseFactoryFfi,
            path,
            seamDatabaseOptions(
              singleInstance: false,
              busyTimeout: Duration.zero,
            ),
            deleteFile: (p) async => deleted.add(p),
          ),
        );
      } catch (e) {
        failure = e;
      }
      await holder.execute('ROLLBACK');
      expect(deleted, isEmpty, reason: 'the file holds the account');
      expect(failure, isNotNull, reason: 'the caller is told, nothing is lost');
    },
  );
}
