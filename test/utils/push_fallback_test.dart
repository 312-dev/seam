// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';
import 'dart:io';

import 'package:fluffychat/utils/push_fallback.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:matrix/matrix.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

const _clientName = 'push fallback test';

class _Plugin extends Fake implements FlutterLocalNotificationsPlugin {}

/// A push for [eventId] in a room, as the homeserver sends it to the
/// gateway: with the device's push key and, in the full format, the
/// message.
PushNotification _push(String eventId) => PushNotification(
  devices: const [
    PushNotificationDevice(
      appId: 'dev.threeonetwo.seam',
      pushkey: 'the-device-push-key',
      data: {'client_name': _clientName},
    ),
  ],
  roomId: '!room:example.org',
  eventId: eventId,
  sender: '@drew:example.org',
  content: const {'msgtype': 'm.text', 'body': 'Lunch at noon?'},
);

PushRetry _retry(String eventId) => PushRetry(
  clientName: _clientName,
  notification: _push(eventId),
  notificationId: 42,
  line: (time: DateTime(2026, 12, 1, 11, 19, 33), text: 'New message'),
  cause: PushFailureCause.network,
);

void main() {
  late Client client;
  final plugin = _Plugin();

  /// The events retried, by every [PushRetries] made with [retries].
  late List<String?> retried;
  PushRetries retries() => PushRetries((client, retry, plugin) async {
    retried.add(retry.notification.eventId);
  });

  /// A sync of the client that worked, and the retries of [of] it set off.
  Future<void> syncWorks(PushRetries of) async {
    client.onSync.add(SyncUpdate(nextBatch: 's${retried.length}'));
    await pumpEventQueue();
    await of.running(_clientName);
  }

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    sqfliteFfiInit();
    client = Client(
      _clientName,
      database: await MatrixSdkDatabase.init(
        _clientName,
        database: await databaseFactoryFfi.openDatabase(':memory:'),
        sqfliteFactory: databaseFactoryFfi,
      ),
    );
    retried = [];
  });

  tearDown(() => client.dispose());

  test('a notification waits for the next sync and is retried once', () async {
    final pending = retries();
    await pending.add(client, _retry(r'$lunch'), plugin);
    expect(pending.isWaiting(_clientName), isTrue);
    expect(retried, isEmpty);

    await syncWorks(pending);
    await syncWorks(pending);

    expect(retried, [r'$lunch']);
    expect(pending.isWaiting(_clientName), isFalse);
  });

  test('a run can be waited for', () async {
    final pending = retries();
    await pending.add(client, _retry(r'$lunch'), plugin);

    await pending.run(client).timeout(const Duration(seconds: 5));

    expect(retried, [r'$lunch']);
  });

  test('notifications waiting survive a restart of the app', () async {
    final before = retries();
    await before.add(client, _retry(r'$lunch'), plugin);
    // The app stops, forgetting all it held, and starts again: a new list,
    // read from the shared preferences.
    before.reset();
    final restarted = retries();
    await restarted.watch([client], plugin);
    await syncWorks(restarted);

    expect(retried, [r'$lunch']);
    final store = await SharedPreferences.getInstance();
    expect(store.containsKey(PushRetries.storeKey), isFalse);
  });

  test('keep neither the push key nor the message on disk', () async {
    await retries().add(client, _retry(r'$lunch'), plugin);

    final stored = (await SharedPreferences.getInstance()).getString(
      PushRetries.storeKey,
    )!;
    expect(stored, contains(r'$lunch'));
    expect(stored, isNot(contains('the-device-push-key')));
    expect(stored, isNot(contains('Lunch at noon?')));

    final restored = retries();
    await restored.watch([client], plugin);
    expect(restored.isWaiting(_clientName), isTrue);
  });

  test('the line a restored notification stands in for is kept', () async {
    final retry = _retry(r'$lunch');
    final restored = PushRetry.fromJson(retry.toJson());

    expect(restored.notificationId, 42);
    expect(restored.notification.roomId, '!room:example.org');
    expect(restored.notification.eventId, r'$lunch');
    expect(
      restored.standsIn(
        Message('New message', DateTime(2026, 12, 1, 11, 19, 33), null),
      ),
      isTrue,
    );
    expect(
      restored.standsIn(
        Message('Lunch at noon?', DateTime(2026, 12, 1, 11, 19, 33), null),
      ),
      isFalse,
    );
  });

  test(
    'at most ${PushRetries.maxWaiting} wait, the oldest going first',
    () async {
      final pending = retries();
      for (var i = 0; i <= PushRetries.maxWaiting; i++) {
        await pending.add(client, _retry('\$e$i'), plugin);
      }

      await syncWorks(pending);

      expect(retried, hasLength(PushRetries.maxWaiting));
      expect(retried.first, r'$e1');
    },
  );

  group('the cause of a failure', () {
    test('is the network when the homeserver cannot be reached', () {
      expect(
        PushFailureCause.of(http.ClientException('Failed host lookup')),
        PushFailureCause.network,
      );
      expect(
        PushFailureCause.of(
          const SocketException('Software caused connection abort'),
        ),
        PushFailureCause.network,
      );
    });

    test('is time when it took too long', () {
      expect(
        PushFailureCause.of(TimeoutException('no answer')),
        PushFailureCause.timeout,
      );
    });

    test('is the token only for M_UNKNOWN_TOKEN', () {
      expect(
        PushFailureCause.of(
          MatrixException.fromJson({'errcode': 'M_UNKNOWN_TOKEN'}),
        ),
        PushFailureCause.token,
      );
      expect(
        PushFailureCause.of(
          MatrixException.fromJson({'errcode': 'M_FORBIDDEN'}),
        ),
        PushFailureCause.other,
      );
    });

    test('is retried unless it is something else', () {
      expect(PushFailureCause.of(StateError('boom')).retried, isFalse);
      expect(
        [
          for (final cause in PushFailureCause.values)
            if (cause.retried) cause,
        ],
        [
          PushFailureCause.network,
          PushFailureCause.timeout,
          PushFailureCause.token,
          PushFailureCause.undecryptable,
        ],
      );
    });
  });
}
