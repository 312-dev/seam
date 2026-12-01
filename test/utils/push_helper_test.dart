// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

// ignore_for_file: deprecated_member_use

import 'dart:async';
import 'dart:io';
import 'dart:ui';

import 'package:fluffychat/config/app_config.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/utils/matrix_features.dart';
import 'package:fluffychat/utils/merged_contacts/store.dart';
import 'package:fluffychat/utils/push_helper.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:matrix/matrix.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

const _clientName = 'push helper test';
const _userId = '@me:example.org';
const _drew = '@drew:example.org';
const _roomId = '!room:example.org';
const _devices = [
  PushNotificationDevice(data: {'client_name': _clientName}),
];

/// A client whose push event lookup, one-shot sync and token refresh the
/// test controls.
class _PushClient extends Client {
  _PushClient({required super.database})
    : super(
        _clientName,
        onSoftLogout: (client) async {
          final push = client as _PushClient;
          // As on a phone that has just lost its network: the SDK logs it
          // and keeps the token.
          if (push.refreshFails) {
            throw const SocketException('Failed host lookup');
          }
          push.refreshes++;
          client.accessToken = 'fresh';
          push.expiresAt = DateTime.now().add(const Duration(minutes: 5));
        },
      );

  /// What `getEventByPushNotification` does; null answers "no event".
  Future<Event?> Function() loadEvent = () async => null;

  /// What `oneShotSync` does; completes by default without a sync update.
  Future<void> Function() oneShot = () async {};

  /// How many times the soft logout handler refreshed the token.
  int refreshes = 0;

  /// Whether the soft logout handler fails to reach the homeserver.
  bool refreshFails = false;

  DateTime? expiresAt;

  @override
  String? get userID => _userId;

  @override
  DateTime? get accessTokenExpiresAt => expiresAt;

  /// Every message notifies, as the homeserver's default rules have it.
  @override
  PushruleEvaluator get pushruleEvaluator => PushruleEvaluator.fromRuleset(
    PushRuleSet(
      override: [
        PushRule(
          actions: ['notify'],
          conditions: [],
          default$: true,
          enabled: true,
          ruleId: '.test.notify',
        ),
      ],
    ),
  );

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

/// A notification a push showed.
typedef _Shown = ({
  int id,
  String? title,
  String? body,
  NotificationDetails? details,
  String? payload,
});

/// Records the notification calls a push makes.
class _FakePlugin extends Fake implements FlutterLocalNotificationsPlugin {
  final notifications = <_Shown>[];
  final cancelled = <int>[];
  var cancelledAll = false;
  var cancelFails = false;

  /// The bodies of the notifications shown, in order.
  List<String?> get shown => [for (final n in notifications) n.body];

  @override
  Future<void> show({
    required int id,
    String? title,
    String? body,
    NotificationDetails? notificationDetails,
    String? payload,
  }) async => notifications.add((
    id: id,
    title: title,
    body: body,
    details: notificationDetails,
    payload: payload,
  ));

  @override
  Future<void> cancel({required int id, String? tag}) async =>
      cancelFails ? throw StateError('cancel failed') : cancelled.add(id);

  @override
  Future<void> cancelAll() async => cancelledAll = true;

  @override
  T? resolvePlatformSpecificImplementation<
    T extends FlutterLocalNotificationsPlatform
  >() => null;
}

/// [_roomId] as this device knows it: a group named "Climbing" with Drew.
Room _knownRoom(Client client) {
  final room = Room(id: _roomId, client: client);
  room.setState(
    StrippedStateEvent(
      type: EventTypes.RoomName,
      content: {'name': 'Climbing'},
      senderId: _drew,
      stateKey: '',
    ),
  );
  for (final (user, name) in [(_drew, 'Drew'), (_userId, 'Me')]) {
    room.setState(
      StrippedStateEvent(
        type: EventTypes.RoomMember,
        content: {'membership': 'join', 'displayname': name},
        senderId: user,
        stateKey: user,
      ),
    );
  }
  client.rooms.add(room);
  return room;
}

/// Drew's message [body] in [room].
Event _message(Room room, String body) => Event(
  content: {'msgtype': MessageTypes.Text, 'body': body},
  type: EventTypes.Message,
  eventId: r'$event',
  senderId: _drew,
  originServerTs: DateTime(2026, 12, 1, 11, 19),
  room: room,
);

/// What a homeserver answers to an access token it no longer takes.
MatrixException _unknownToken() => MatrixException.fromJson({
  'errcode': 'M_UNKNOWN_TOKEN',
  'error': 'Access token has expired',
  'soft_logout': true,
});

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
    MergedContactsStore.disposeFor(client);
    MatrixFeatures.disposeFor(client);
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

  /// The warnings that say a push fell back, and why.
  List<LogEvent> fallbackWarnings() => Logs().outputEvents
      .where(
        (e) => e.level == Level.warning && e.title.startsWith('Push fallback'),
      )
      .toList();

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

  group('a push whose access token the homeserver turns down', () {
    const withEvent = PushNotification(
      devices: _devices,
      roomId: _roomId,
      eventId: r'$event',
    );
    late Room room;

    setUp(() {
      room = _knownRoom(client);
      client.accessToken = 'stale';
      // Not due by the phone's clock: the homeserver ended it early.
      client.expiresAt = DateTime.now().add(const Duration(minutes: 4));
    });

    test('refreshes it and fetches the message once more', () async {
      final tokens = <String?>[];
      client.loadEvent = () async {
        tokens.add(client.accessToken);
        if (client.accessToken != 'fresh') throw _unknownToken();
        return _message(room, 'Lunch at noon?');
      };

      await push(withEvent);

      expect(client.refreshes, 1);
      expect(tokens, ['stale', 'fresh']);
      expect(plugin.shown, ['Lunch at noon?']);
      expect(fallbackWarnings(), isEmpty);
    });

    test('that cannot be refreshed falls back, naming the refresh', () async {
      client.refreshFails = true;
      client.loadEvent = () => Future.error(_unknownToken());

      await expectLater(push(withEvent), throwsA(isA<MatrixException>()));

      expect(client.accessToken, 'stale');
      expect(
        fallbackWarnings().single.title,
        contains(
          'token refresh failed: MatrixException M_UNKNOWN_TOKEN, token',
        ),
      );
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
