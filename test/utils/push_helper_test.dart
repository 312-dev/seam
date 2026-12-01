// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

// ignore_for_file: deprecated_member_use

import 'dart:async';
import 'dart:ui';

import 'package:fluffychat/config/app_config.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/utils/push_helper.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:matrix/matrix.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

const _clientName = 'push helper test';
const _userId = '@me:example.org';
const _roomId = '!room:example.org';
const _devices = [
  PushNotificationDevice(data: {'client_name': _clientName}),
];

/// A client whose push event lookup and one-shot sync the test controls.
class _PushClient extends Client {
  _PushClient({required super.database}) : super(_clientName);

  /// What `getEventByPushNotification` does; null answers "no event".
  Future<Event?> Function() loadEvent = () async => null;

  /// What `oneShotSync` does; completes by default without a sync update.
  Future<void> Function() oneShot = () async {};

  @override
  String? get userID => _userId;

  @override
  Future<Event?> getEventByPushNotification(
    PushNotification notification, {
    bool storeInDatabase = true,
    Duration timeoutForServerRequests = const Duration(seconds: 8),
    bool returnNullIfSeen = true,
  }) => loadEvent();

  @override
  Future<void> oneShotSync({Duration? timeout}) => oneShot();
}

/// Records the notification calls a push makes.
class _FakePlugin extends Fake implements FlutterLocalNotificationsPlugin {
  final shown = <String?>[];
  final cancelled = <int>[];
  var cancelledAll = false;
  var cancelFails = false;

  @override
  Future<void> show({
    required int id,
    String? title,
    String? body,
    NotificationDetails? notificationDetails,
    String? payload,
  }) async => shown.add(body);

  @override
  Future<void> cancel({required int id, String? tag}) async =>
      cancelFails ? throw StateError('cancel failed') : cancelled.add(id);

  @override
  Future<void> cancelAll() async => cancelledAll = true;
}

/// A sync in which [_roomId] was read on another device.
SyncUpdate _roomReadSync() => SyncUpdate.fromJson({
  'next_batch': 's1',
  'rooms': {
    'join': {
      _roomId: {
        'ephemeral': {
          'events': [
            {
              'type': 'm.receipt',
              'content': {
                r'$event': {
                  'm.read': {_userId: <String, Object?>{}},
                },
              },
            },
          ],
        },
        'unread_notifications': {'notification_count': 0},
      },
    },
  },
});

void main() {
  late _PushClient client;
  late _FakePlugin plugin;
  late L10n l10n;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    sqfliteFfiInit();
    client = _PushClient(
      database: await MatrixSdkDatabase.init(
        _clientName,
        database: await databaseFactoryFfi.openDatabase(':memory:'),
        sqfliteFactory: databaseFactoryFfi,
      ),
    );
    plugin = _FakePlugin();
    l10n = await L10n.delegate.load(const Locale('en'));
    Logs().outputEvents.clear();
  });

  tearDown(() {
    pushTimeout = const Duration(seconds: 30);
    return client.dispose();
  });

  Future<void> push(PushNotification notification) => pushHelper(
    notification,
    clients: [client],
    l10n: l10n,
    flutterLocalNotificationsPlugin: plugin,
  );

  // A push that only changed the unread count: no event id.
  const clearing = PushNotification(
    devices: _devices,
    roomId: _roomId,
    counts: PushNotificationCounts(unread: 3),
  );

  Future<bool> crashReportWritten() async =>
      (await SharedPreferences.getInstance()).containsKey(
        AppConfig.pushHelperCrashReportKey,
      );

  group('clearing push', () {
    test('whose sync never completed does nothing and shows nothing', () async {
      // The one-shot sync fails, so the client has no sync update.
      client.oneShot = () => Future.error(TimeoutException('no sync'));
      expect(client.onSync.value, isNull);

      await push(clearing);

      expect(plugin.shown, isEmpty);
      expect(plugin.cancelled, isEmpty);
      expect(await crashReportWritten(), isFalse);
    });

    test('cancels the notifications of rooms read in the sync', () async {
      client.oneShot = () async => client.onSync.add(_roomReadSync());

      await push(clearing);

      expect(plugin.cancelled, ['${_clientName}_$_roomId'.hashCode]);
      expect(plugin.shown, isEmpty);
    });

    test('that fails while clearing shows no fallback', () async {
      client.oneShot = () async => client.onSync.add(_roomReadSync());
      plugin.cancelFails = true;

      await expectLater(push(clearing), throwsStateError);

      expect(plugin.shown, isEmpty);
    });
  });

  group('a push shown without its message logs why', () {
    const withEvent = PushNotification(
      devices: _devices,
      roomId: _roomId,
      eventId: r'$secret',
    );

    /// The warnings that say a push fell back, and why.
    List<LogEvent> fallbackWarnings() => Logs().outputEvents
        .where(
          (e) =>
              e.level == Level.warning && e.title.startsWith('Push fallback'),
        )
        .toList();

    test('naming the step, the error and its cause, not the request', () async {
      client.loadEvent = () => Future.error(
        http.ClientException(
          "Failed host lookup: 'example.org'",
          Uri.parse(
            'https://example.org/_matrix/client/v3/rooms/$_roomId/event/%24secret',
          ),
        ),
      );

      await expectLater(push(withEvent), throwsA(isA<http.ClientException>()));

      final warning = fallbackWarnings().single;
      expect(warning.title, contains('fetch event failed'));
      expect(warning.title, contains('ClientException'));
      expect(warning.title, contains('network'));
      expect(warning.exception, isNull);
      expect(warning.title, isNot(contains('secret')));
      expect(warning.title, isNot(contains('example.org')));
    });

    test('when the push runs out of time', () async {
      pushTimeout = const Duration(milliseconds: 50);
      client.loadEvent = () => Completer<Event?>().future;

      await expectLater(push(withEvent), throwsA(isA<TimeoutException>()));

      final warning = fallbackWarnings().single;
      expect(warning.title, contains('fetch event timed out'));
      expect(warning.title, contains('TimeoutException'));
      expect(warning.title, contains('timeout'));
    });
  });

  group('push with an event', () {
    test('shows the fallback when loading the event fails', () async {
      client.loadEvent = () => Future.error(StateError('boom'));

      await expectLater(
        push(
          const PushNotification(
            devices: _devices,
            roomId: _roomId,
            eventId: r'$event',
          ),
        ),
        throwsStateError,
      );

      expect(plugin.shown, [l10n.openAppToReadMessages]);
    });
  });
}
