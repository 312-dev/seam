// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

// ignore_for_file: deprecated_member_use

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui';

import 'package:fluffychat/config/app_config.dart';
import 'package:fluffychat/config/setting_keys.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/utils/android_conversation_notifications.dart';
import 'package:fluffychat/utils/chat_categories/category_rules.dart';
import 'package:fluffychat/utils/chat_categories/category_settings.dart';
import 'package:fluffychat/utils/fallback_avatar_image.dart';
import 'package:fluffychat/utils/matrix_features.dart';
import 'package:fluffychat/utils/merged_contacts/person_photo.dart';
import 'package:fluffychat/utils/merged_contacts/store.dart';
import 'package:fluffychat/utils/platform_infos.dart';
import 'package:fluffychat/utils/push_helper.dart';
import 'package:flutter/services.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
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

  /// The push whose event was asked for last.
  PushNotification? fetching;

  /// How many times an event was asked for.
  int fetches = 0;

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
  }) {
    fetching = notification;
    fetches++;
    return loadEvent();
  }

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

  /// How many notifications fail to show before they show again.
  var failingShows = 0;

  /// The notifications showing, by id, as the system's shade holds them.
  final active = <int, _Shown>{};

  /// The bodies of the notifications shown, in order.
  List<String?> get shown => [for (final n in notifications) n.body];

  /// The messaging style of the notification [id] while it shows, as
  /// Android reads it back: a copy.
  ///
  /// As the plugin's getActiveNotificationMessagingStyle reads it: a
  /// person's picture comes back only when it is a drawable resource or a
  /// content URI, so one given as bytes comes back as none.
  MessagingStyleInformation? styleOf(int id) {
    final style = active[id]?.details?.android?.styleInformation;
    if (style is! MessagingStyleInformation) return null;
    Person? readBack(Person? person) => person == null
        ? null
        : Person(
            bot: person.bot,
            icon:
                person.icon is DrawableResourceAndroidIcon ||
                    person.icon is ContentUriAndroidIcon
                ? person.icon
                : null,
            important: person.important,
            key: person.key,
            name: person.name,
            uri: person.uri,
          );
    return MessagingStyleInformation(
      readBack(style.person)!,
      conversationTitle: style.conversationTitle,
      groupConversation: style.groupConversation,
      messages: [
        for (final message in style.messages ?? const <Message>[])
          Message(
            message.text,
            message.timestamp,
            readBack(message.person),
            dataMimeType: message.dataMimeType,
            dataUri: message.dataUri,
          ),
      ],
    );
  }

  /// The lines of the notification [id] while it shows.
  List<String> linesOf(int id) => [
    for (final message in styleOf(id)?.messages ?? const <Message>[])
      message.text,
  ];

  @override
  Future<void> show({
    required int id,
    String? title,
    String? body,
    NotificationDetails? notificationDetails,
    String? payload,
  }) async {
    if (failingShows > 0) {
      failingShows--;
      throw PlatformException(code: 'error', message: 'cannot show');
    }
    final shown = (
      id: id,
      title: title,
      body: body,
      details: notificationDetails,
      payload: payload,
    );
    notifications.add(shown);
    active[id] = shown;
  }

  @override
  Future<void> cancel({required int id, String? tag}) async {
    if (cancelFails) throw StateError('cancel failed');
    cancelled.add(id);
    active.remove(id);
  }

  @override
  Future<List<ActiveNotification>> getActiveNotifications() async => [
    for (final shown in active.values)
      ActiveNotification(
        id: shown.id,
        groupKey: shown.details?.android?.groupKey,
        title: shown.title,
        body: shown.body,
        payload: shown.payload,
      ),
  ];

  @override
  Future<void> cancelAll() async => cancelledAll = true;

  /// The Android side, when a test runs as Android.
  _FakeAndroidPlugin? android;

  @override
  T? resolvePlatformSpecificImplementation<
    T extends FlutterLocalNotificationsPlatform
  >() {
    final android = this.android;
    return android is T ? android as T : null;
  }
}

/// Android's notification channels, as the plugin makes them: none until
/// made, as on a fresh install.
class _FakeAndroidPlugin extends Fake
    implements AndroidFlutterLocalNotificationsPlugin {
  /// The channels made, by id, in order.
  final channels = <String>[];

  @override
  Future<void> createNotificationChannel(
    AndroidNotificationChannel notificationChannel,
  ) async {
    if (!channels.contains(notificationChannel.id)) {
      channels.add(notificationChannel.id);
    }
  }

  @override
  Future<void> createNotificationChannelGroup(
    AndroidNotificationChannelGroup notificationChannelGroup,
  ) async {}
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
Event _message(
  Room room,
  String body, {
  String id = r'$event',
  DateTime? time,
}) => Event(
  content: {'msgtype': MessageTypes.Text, 'body': body},
  type: EventTypes.Message,
  eventId: id,
  senderId: _drew,
  originServerTs: time ?? DateTime(2026, 12, 1, 11, 19),
  room: room,
);

/// Drew's message in [room] as it comes without its room key.
Event _undecryptable(Room room, {DateTime? time}) => Event(
  content: {
    'msgtype': MessageTypes.BadEncrypted,
    'body': 'The sender has not sent us the session key.',
    'can_request_session': true,
  },
  type: EventTypes.Encrypted,
  eventId: r'$event',
  senderId: _drew,
  originServerTs: time ?? DateTime(2026, 12, 1, 11, 20),
  room: room,
);

/// Waits for [done], checking every few milliseconds for up to 5 seconds.
Future<void> _until(bool Function() done) async {
  for (var i = 0; i < 500 && !done(); i++) {
    await Future<void>.delayed(const Duration(milliseconds: 10));
  }
}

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
  final androidMessagingStyle = shownMessagingStyle;
  late _PushClient client;
  late _FakePlugin plugin;
  late L10n l10n;

  late Directory files;

  setUp(() async {
    // One notification per conversation, as on Windows, whatever the host:
    // Apple platforms show one per message and clear them another way.
    PlatformInfos.debugOperatingSystem = 'windows';
    SharedPreferences.setMockInitialValues({});
    sqfliteFfiInit();
    files = await Directory.systemTemp.createTemp('push_helper_test');
    client = _PushClient(
      database: await MatrixSdkDatabase.init(
        _clientName,
        database: await databaseFactoryFfi.openDatabase(':memory:'),
        sqfliteFactory: databaseFactoryFfi,
        // Where the file cache keeps the pictures downloaded before.
        fileStorageLocation: files.uri,
      ),
    );
    plugin = _FakePlugin();
    shownMessagingStyle = (id) async => plugin.styleOf(id);
    l10n = await L10n.delegate.load(const Locale('en'));
    Logs().outputEvents.clear();
  });

  tearDown(() async {
    PlatformInfos.debugOperatingSystem = null;
    pushTimeout = const Duration(seconds: 30);
    shownMessagingStyle = androidMessagingStyle;
    pushRetries.reset();
    MergedContactsStore.disposeFor(client);
    MatrixFeatures.disposeFor(client);
    await client.dispose();
    await files.delete(recursive: true);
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

  group('a push that cannot load its message', () {
    const withEvent = PushNotification(
      devices: _devices,
      roomId: _roomId,
      eventId: r'$event',
    );
    final offline = http.ClientException(
      "Failed host lookup: 'element.example.org'",
    );

    MessagingStyleInformation styleOf(_Shown shown) =>
        shown.details!.android!.styleInformation as MessagingStyleInformation;

    test('that was redacted or is out of reach shows nothing', () async {
      _knownRoom(client);
      // What the SDK throws when neither the event nor /notifications has
      // the message.
      client.loadEvent = () => Future.error(
        Exception('Unable to find event for this push notification!'),
      );

      await push(withEvent);

      expect(plugin.notifications, isEmpty);
      expect(fallbackWarnings(), isEmpty);
    });

    test('shows its room with "New message", as the room\'s own '
        'notification', () async {
      _knownRoom(client);
      client.loadEvent = () => Future.error(offline);

      await expectLater(push(withEvent), throwsA(isA<http.ClientException>()));

      final shown = plugin.notifications.single;
      expect(shown.title, 'Climbing');
      expect(shown.body, l10n.notificationNewMessage);
      // The id, channel, group and shortcut of the room's messages.
      expect(shown.id, '${_clientName}_$_roomId'.hashCode);
      expect(shown.payload, '$_clientName|$_roomId|\$event');
      final android = shown.details!.android!;
      expect(
        android.channelId,
        AndroidConversationNotifications.channelIdOf(_roomId),
      );
      expect(android.groupKey, _clientName);
      expect(android.shortcutId, _roomId);
      expect(android.category, AndroidNotificationCategory.message);
      final style = styleOf(shown);
      expect(style.conversationTitle, 'Climbing');
      expect(style.groupConversation, isTrue);
      expect(style.messages!.single.text, l10n.notificationNewMessage);
      // The push names no sender: the line goes under the room's name.
      expect(style.messages!.single.person!.name, 'Climbing');
      expect(
        fallbackWarnings().single.title,
        allOf(
          contains('fetch event failed: ClientException, network'),
          contains('shown in the conversation'),
        ),
      );
    });

    test('names the sender the push carries', () async {
      _knownRoom(client);
      client.loadEvent = () => Future.error(offline);

      await expectLater(
        push(
          const PushNotification(
            devices: _devices,
            roomId: _roomId,
            eventId: r'$event',
            sender: _drew,
            senderDisplayName: 'Drew Andersen',
          ),
        ),
        throwsA(isA<http.ClientException>()),
      );

      final line = styleOf(plugin.notifications.single).messages!.single;
      expect(line.person!.name, 'Drew Andersen');
      expect(line.person!.key, _drew);
      expect(line.text, l10n.notificationNewMessage);
    });

    test('names the sender of the message in the database', () async {
      final room = _knownRoom(client);
      await client.database.transaction(
        () => client.database.storeEventUpdate(
          _roomId,
          _message(room, 'Lunch at noon?'),
          EventUpdateType.timeline,
          client,
        ),
      );
      client.loadEvent = () => Future.error(offline);

      await expectLater(push(withEvent), throwsA(isA<http.ClientException>()));

      final shown = plugin.notifications.single;
      final line = styleOf(shown).messages!.single;
      expect(line.person!.name, 'Drew');
      // The line stays "New message": the message itself is not shown.
      expect(shown.body, l10n.notificationNewMessage);
      expect(line.text, l10n.notificationNewMessage);
    });

    test('takes pictures from the cache and asks nothing of the '
        'homeserver', () async {
      final room = _knownRoom(client);
      final chatPicture = Uri.parse('mxc://example.org/climbing');
      room.setState(
        StrippedStateEvent(
          type: EventTypes.RoomAvatar,
          content: {'url': '$chatPicture'},
          senderId: _drew,
          stateKey: '',
        ),
      );
      // The user's own picture is not cached.
      room.setState(
        StrippedStateEvent(
          type: EventTypes.RoomMember,
          content: {
            'membership': 'join',
            'displayname': 'Me',
            'avatar_url': 'mxc://example.org/me',
          },
          senderId: _userId,
          stateKey: _userId,
        ),
      );
      client.homeserver = Uri.parse('https://example.org');
      final cached = (await renderFallbackAvatar('Climbing photo'))!;
      await client.database.storeFile(
        chatPicture.getThumbnail(
          client,
          width: 128,
          height: 128,
          method: ThumbnailMethod.crop,
          animated: false,
        ),
        cached,
        0,
      );
      final requests = <Uri>[];
      client.httpClient = MockClient((request) async {
        requests.add(request.url);
        return http.Response('{"errcode":"M_UNKNOWN"}', 500);
      });
      client.loadEvent = () => Future.error(offline);

      await expectLater(push(withEvent), throwsA(isA<http.ClientException>()));

      final line = styleOf(plugin.notifications.single).messages!.single;
      expect((line.person!.icon! as ByteArrayAndroidIcon).data, cached);
      expect(requests, isEmpty);
    });

    test('that cannot be decrypted shows its sender with "New '
        'message"', () async {
      final room = _knownRoom(client);
      client.loadEvent = () async => _undecryptable(room);

      await push(withEvent);

      final shown = plugin.notifications.single;
      expect(shown.title, 'Climbing');
      expect(shown.body, l10n.notificationNewMessage);
      final line = styleOf(shown).messages!.single;
      expect(line.person!.name, 'Drew');
      expect(line.text, l10n.notificationNewMessage);
      expect(
        fallbackWarnings().single.title,
        contains('decrypt failed: m.bad.encrypted, undecryptable'),
      );
    });

    test('in a room unknown here shows the generic text', () async {
      client.loadEvent = () => Future.error(offline);

      await expectLater(push(withEvent), throwsA(isA<http.ClientException>()));

      expect(plugin.notifications.single.title, l10n.newMessageInFluffyChat);
      expect(plugin.notifications.single.body, l10n.openAppToReadMessages);
      expect(
        fallbackWarnings().single.title,
        contains('shown with the generic text'),
      );
    });

    test(
      'shows the generic text when the room\'s notification fails',
      () async {
        _knownRoom(client);
        plugin.failingShows = 1;
        client.loadEvent = () => Future.error(offline);

        await expectLater(
          push(withEvent),
          throwsA(isA<http.ClientException>()),
        );

        expect(plugin.notifications.single.body, l10n.openAppToReadMessages);
        expect(
          fallbackWarnings().single.title,
          contains('shown with the generic text'),
        );
      },
    );
  });

  group('a notification shown without its message', () {
    const lunch = PushNotification(
      devices: _devices,
      roomId: _roomId,
      eventId: r'$lunch',
    );
    final offline = http.ClientException(
      "Failed host lookup: 'element.example.org'",
    );
    final conversation = '${_clientName}_$_roomId'.hashCode;
    late Room room;
    var online = false;

    /// Drew's messages, by event id, as the homeserver has them.
    late Map<String, Event> server;

    setUp(() {
      room = _knownRoom(client);
      online = false;
      server = {
        r'$earlier': _message(
          room,
          'Are you around?',
          id: r'$earlier',
          time: DateTime(2026, 12, 1, 11, 10),
        ),
        r'$lunch': _message(room, 'Lunch at noon?', id: r'$lunch'),
        r'$later': _message(
          room,
          'See you there',
          id: r'$later',
          time: DateTime(2026, 12, 1, 11, 25),
        ),
      };
      client.loadEvent = () async {
        if (!online) throw offline;
        return server[client.fetching!.eventId];
      };
    });

    PushNotification pushOf(String eventId) =>
        PushNotification(devices: _devices, roomId: _roomId, eventId: eventId);

    /// A sync of the client that worked, and the retries it set off.
    Future<void> syncWorks() async {
      client.onSync.add(SyncUpdate(nextBatch: 's${client.fetches}'));
      await pumpEventQueue();
      await pushRetries.running(_clientName);
    }

    test('takes its message in place after the next sync', () async {
      online = true;
      await push(pushOf(r'$earlier'));
      online = false;
      await expectLater(push(lunch), throwsA(isA<http.ClientException>()));
      expect(plugin.linesOf(conversation), [
        'Are you around?',
        l10n.notificationNewMessage,
      ]);

      online = true;
      await syncWorks();

      expect(plugin.active.keys, [conversation]);
      expect(plugin.linesOf(conversation), [
        'Are you around?',
        'Lunch at noon?',
      ]);
      // It was showing already: taking the message does not alert again.
      expect(
        plugin.active[conversation]!.details!.android!.onlyAlertOnce,
        isTrue,
      );
    });

    test('is left alone when it was dismissed', () async {
      await expectLater(push(lunch), throwsA(isA<http.ClientException>()));
      plugin.active.clear();

      online = true;
      await syncWorks();

      expect(plugin.notifications, hasLength(1));
      expect(plugin.active, isEmpty);
      // Gone before it was retried, so the message was not fetched again.
      expect(client.fetches, 1);
    });

    test('is retried once', () async {
      await expectLater(push(lunch), throwsA(isA<http.ClientException>()));

      await syncWorks();
      await syncWorks();

      expect(client.fetches, 2);
      expect(plugin.linesOf(conversation), [l10n.notificationNewMessage]);
      expect(
        Logs().outputEvents.where((e) => e.title.startsWith('Push retry')),
        isNotEmpty,
      );
    });

    test(
      'is never shown beside the message of a push that finishes late',
      () async {
        pushTimeout = const Duration(milliseconds: 50);
        final late = Completer<Event?>();
        client.loadEvent = () => client.fetches == 1
            ? late.future
            : Future.value(server[client.fetching!.eventId]);

        await expectLater(push(lunch), throwsA(isA<TimeoutException>()));
        expect(plugin.linesOf(conversation), [l10n.notificationNewMessage]);

        late.complete(server[r'$lunch']);
        await _until(
          () =>
              plugin.notifications.length > 1 ||
              Logs().outputEvents.any((e) => e.title.contains('finished late')),
        );
        expect(plugin.notifications, hasLength(1));
        expect(plugin.linesOf(conversation), [l10n.notificationNewMessage]);

        pushTimeout = const Duration(seconds: 30);
        await syncWorks();
        expect(plugin.linesOf(conversation), ['Lunch at noon?']);
      },
    );

    test('is retried by a later push when no sync loop runs', () async {
      // Each one-shot sync works once the homeserver can be reached.
      client.oneShot = () async {
        if (online) client.onSync.add(SyncUpdate(nextBatch: 'one shot'));
      };
      await expectLater(push(lunch), throwsA(isA<http.ClientException>()));

      online = true;
      await push(pushOf(r'$later'));

      expect(plugin.linesOf(conversation), ['Lunch at noon?', 'See you there']);
    });

    test('of a message that could not be decrypted takes it once its key '
        'comes', () async {
      var keys = false;
      final time = DateTime(2026, 12, 1, 11, 20);
      client.loadEvent = () async => keys
          ? _message(room, 'Lunch at noon?', id: r'$lunch', time: time)
          : _undecryptable(room, time: time);
      // The app runs in the background, so a push syncs once itself.
      client.oneShot = () async =>
          client.onSync.add(SyncUpdate(nextBatch: 'one shot'));

      await push(lunch);
      expect(plugin.linesOf(conversation), [l10n.notificationNewMessage]);
      // The push's own sync came before the failure; the retry waits for
      // one after it.
      expect(client.fetches, 1);

      keys = true;
      await syncWorks();

      expect(plugin.linesOf(conversation), ['Lunch at noon?']);
    });

    test(
      'with the generic text takes its message once the room is known',
      () async {
        client.rooms.clear();
        await expectLater(push(lunch), throwsA(isA<http.ClientException>()));
        expect(plugin.active[conversation]!.body, l10n.openAppToReadMessages);

        client.rooms.add(room);
        online = true;
        await syncWorks();

        expect(plugin.active.keys, [conversation]);
        expect(plugin.linesOf(conversation), ['Lunch at noon?']);
      },
    );
  });

  group('on android, on a fresh install with no channels', () {
    const conversations = MethodChannel('chat.fluffy.fluffychat/conversations');
    // An unmanaged phone: no settings from a device administrator.
    const managed = MethodChannel('managed_configurations_method');
    const badger = MethodChannel('flutter_new_badger');
    late _FakeAndroidPlugin android;

    setUp(() {
      PlatformInfos.debugOperatingSystem = 'android';
      android = plugin.android = _FakeAndroidPlugin();
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        ..setMockMethodCallHandler(managed, (_) async => null)
        ..setMockMethodCallHandler(badger, (_) async => null);
      // As Android: a conversation's channel needs its parent to exist.
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(conversations, (call) async {
            if (call.method != 'createConversationChannel') return null;
            final args = call.arguments as Map<Object?, Object?>;
            final parent = args['parentChannelId'] as String;
            if (!android.channels.contains(parent)) {
              throw PlatformException(
                code: 'CHANNEL_ERROR',
                message:
                    'Tried to create a conversation channel without a '
                    'preexisting parent',
              );
            }
            android.channels.add(args['id'] as String);
            return null;
          });
      final room = _knownRoom(client);
      client.loadEvent = () async => _message(room, 'Lunch at noon?');
    });

    tearDown(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        ..setMockMethodCallHandler(conversations, null)
        ..setMockMethodCallHandler(managed, null)
        ..setMockMethodCallHandler(badger, null);
    });

    test('makes the app\'s message channel before the conversation\'s and '
        'shows the message', () async {
      await push(
        const PushNotification(
          devices: _devices,
          roomId: _roomId,
          eventId: r'$event',
        ),
      );
      expect(fallbackWarnings(), isEmpty);
      expect(plugin.shown, isNot(contains(l10n.openAppToReadMessages)));
      expect(
        android.channels.first,
        AppConfig.pushNotificationsChannelId,
        reason: 'the parent first',
      );
      expect(
        android.channels,
        contains(AndroidConversationNotifications.channelIdOf(_roomId)),
      );
    });

    test('keeps no crash report when the homeserver answers with an '
        'error', () async {
      client.loadEvent = () => Future.error(
        MatrixException.fromJson({
          'errcode': 'M_FORBIDDEN',
          'error': 'You are not allowed to view this event',
        }),
      );

      await expectLater(
        push(
          const PushNotification(
            devices: _devices,
            roomId: _roomId,
            eventId: r'$event',
          ),
        ),
        throwsA(isA<MatrixException>()),
      );

      expect(await crashReportWritten(), isFalse);
    });
  });

  group('a conversation\'s next message', () {
    const alex = '@alex:example.org';
    final ownPicture = Uri.parse('mxc://example.org/me');
    late Uint8List ownIcon;

    setUp(() async {
      final room = _knownRoom(client);
      room.setState(
        StrippedStateEvent(
          type: EventTypes.RoomMember,
          content: {'membership': 'join', 'displayname': 'Alex'},
          senderId: alex,
          stateKey: alex,
        ),
      );
      // The user's own picture, from the cache.
      room.setState(
        StrippedStateEvent(
          type: EventTypes.RoomMember,
          content: {
            'membership': 'join',
            'displayname': 'Me',
            'avatar_url': '$ownPicture',
          },
          senderId: _userId,
          stateKey: _userId,
        ),
      );
      client.homeserver = Uri.parse('https://example.org');
      ownIcon = (await renderFallbackAvatar('Me myself'))!;
      await client.database.storeFile(
        ownPicture.getThumbnail(
          client,
          width: 128,
          height: 128,
          method: ThumbnailMethod.crop,
          animated: false,
        ),
        ownIcon,
        0,
      );
      final server = {
        r'$lunch': _message(room, 'Lunch at noon?', id: r'$lunch'),
        r'$later': Event(
          content: {'msgtype': MessageTypes.Text, 'body': 'Count me in'},
          type: EventTypes.Message,
          eventId: r'$later',
          senderId: alex,
          originServerTs: DateTime(2026, 12, 1, 11, 25),
          room: room,
        ),
      };
      client.loadEvent = () async => server[client.fetching!.eventId];
    });

    PushNotification pushOf(String eventId) =>
        PushNotification(devices: _devices, roomId: _roomId, eventId: eventId);

    MessagingStyleInformation posted(int index) =>
        plugin.notifications[index].details!.android!.styleInformation!
            as MessagingStyleInformation;

    Uint8List? iconOf(Person? person) =>
        (person?.icon as ByteArrayAndroidIcon?)?.data;

    test('keeps every sender\'s picture and the user\'s own', () async {
      await push(pushOf(r'$lunch'));
      await push(pushOf(r'$later'));

      final first = posted(0);
      final second = posted(1);
      expect(second.messages!.map((m) => m.text), [
        'Lunch at noon?',
        'Count me in',
      ]);
      final drewIcon = iconOf(first.messages!.single.person);
      expect(drewIcon, isNotNull);
      expect(iconOf(first.person), ownIcon);
      // Read back from the shade, the first line and the user lost their
      // pictures; the repost gives each its own again.
      expect(iconOf(second.messages![0].person), drewIcon);
      expect(iconOf(second.messages![1].person), isNotNull);
      expect(
        iconOf(second.messages![1].person),
        isNot(drewIcon),
        reason: 'Alex has a picture of his own',
      );
      expect(iconOf(second.person), ownIcon);
    });
  });

  test(
    'a photo\'s line says Photo under its sender, not who sent it',
    () async {
      final room = _knownRoom(client);
      client.loadEvent = () async => Event(
        content: {
          'msgtype': MessageTypes.Image,
          'body': 'PXL_1.jpg',
          'url': 'mxc://example.org/photo',
          'info': {'mimetype': 'image/jpeg'},
        },
        type: EventTypes.Message,
        eventId: r'$photo',
        senderId: _drew,
        originServerTs: DateTime(2026, 12, 1, 11, 30),
        room: room,
      );
      await push(
        const PushNotification(
          devices: _devices,
          roomId: _roomId,
          eventId: r'$photo',
        ),
      );
      final style =
          plugin.notifications.single.details!.android!.styleInformation!
              as MessagingStyleInformation;
      final line = style.messages!.single;
      expect(line.text, '🖼️ Photo');
      expect(line.person!.name, 'Drew');
    },
  );

  group('a text sorted into Junk', () {
    const ghost = '@gmessages_12095550133:example.org';
    late Room room;

    setUp(() {
      room = _knownRoom(client);
      // A chat with an unknown number over Google Messages, named after it.
      room.setState(
        StrippedStateEvent(
          type: EventTypes.RoomName,
          content: {'name': '+1 209 555 0133'},
          senderId: ghost,
          stateKey: '',
        ),
      );
      room.setState(
        StrippedStateEvent(
          type: EventTypes.RoomMember,
          content: {'membership': 'join', 'displayname': '+1 209 555 0133'},
          senderId: ghost,
          stateKey: ghost,
        ),
      );
      client.accountData['m.direct'] = BasicEvent(
        type: 'm.direct',
        content: {
          ghost: [_roomId],
        },
      );
    });

    Event text(String body) => Event(
      content: {'msgtype': MessageTypes.Text, 'body': body},
      type: EventTypes.Message,
      eventId: r'$event',
      senderId: ghost,
      originServerTs: DateTime(2026, 12, 1, 11, 19),
      room: room,
    );

    const withEvent = PushNotification(
      devices: _devices,
      roomId: _roomId,
      eventId: r'$event',
    );

    test('shows no notification', () async {
      client.loadEvent = () async =>
          text('You have an unpaid toll of \$4.15. Pay now: toll-pay.example');
      await push(withEvent);
      expect(plugin.notifications, isEmpty);
    });

    test('from the same number, a text outside Junk notifies', () async {
      client.loadEvent = () async =>
          text('Hey! We met at the party, it is Nina');
      await push(withEvent);
      expect(plugin.notifications, hasLength(1));
    });

    test('with Junk switched off, the scam notifies', () async {
      client.accountData[ChatCategorySettings.accountDataType] = BasicEvent(
        type: ChatCategorySettings.accountDataType,
        content: {
          'version': 1,
          'categories': {ChatCategory.junk.name: false},
        },
      );
      client.loadEvent = () async =>
          text('You have an unpaid toll of \$4.15. Pay now: toll-pay.example');
      await push(withEvent);
      expect(plugin.notifications, hasLength(1));
    });
  });

  group('a one-to-one chat\'s notification', () {
    late Directory photos;
    final photo = Uint8List.fromList(List.generate(48, (i) => i * 5));

    setUp(() async {
      photos = Directory.systemTemp.createTempSync('address_book_photos');
      AddressBookPhotos.debugDirectory = photos;
      AddressBookPhotos.debugReset();
      final room = _knownRoom(client);
      // Drew's chat, with a picture of its own on the network.
      room.setState(
        StrippedStateEvent(
          type: EventTypes.RoomAvatar,
          content: {'url': 'mxc://example.org/drew'},
          senderId: _drew,
          stateKey: '',
        ),
      );
      client.accountData['m.direct'] = BasicEvent(
        type: 'm.direct',
        content: {
          _drew: [_roomId],
        },
      );
      // The bridge's profile gives Drew's number, as the app cached it.
      await (await AppSettings.init(loadWebConfigFile: false)).setString(
        'chat.fluffy.merged_contacts.profile.$_drew',
        jsonEncode({
          'fetched': DateTime.now().millisecondsSinceEpoch,
          'value': ['tel:+14045550123'],
        }),
      );
      client.loadEvent = () async => _message(room, 'On my way');
    });

    tearDown(() {
      AddressBookPhotos.debugDirectory = null;
      AddressBookPhotos.debugReset();
      photos.deleteSync(recursive: true);
    });

    const withEvent = PushNotification(
      devices: _devices,
      roomId: _roomId,
      eventId: r'$event',
    );

    Uint8List? senderIcon() =>
        ((plugin.notifications.single.details!.android!.styleInformation!
                        as MessagingStyleInformation)
                    .messages!
                    .single
                    .person!
                    .icon
                as ByteArrayAndroidIcon?)
            ?.data;

    test('shows the person\'s address book photo, read from the app\'s '
        'storage in a fresh isolate', () async {
      await AddressBookPhotos.keep({'+14045550123': photo});
      AddressBookPhotos.debugReset();
      await push(withEvent);
      expect(senderIcon(), photo);
    });

    test('without one, the network\'s picture or initials', () async {
      await push(withEvent);
      expect(senderIcon(), isNotNull);
      expect(senderIcon(), isNot(photo));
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

  for (final os in ['macos', 'ios']) {
    group('on $os', () {
      const badger = MethodChannel('flutter_new_badger');
      late List<String> badges;
      late Room room;

      setUp(() {
        PlatformInfos.debugOperatingSystem = os;
        badges = [];
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(badger, (call) async {
              badges.add('${call.method} ${call.arguments ?? ''}'.trim());
              return null;
            });
        room = _knownRoom(client);
        final server = {
          r'$lunch': _message(room, 'Lunch at noon?', id: r'$lunch'),
          r'$later': _message(
            room,
            'See you there',
            id: r'$later',
            time: DateTime(2026, 12, 1, 11, 25),
          ),
        };
        client.loadEvent = () async => server[client.fetching!.eventId];
      });

      tearDown(
        () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(badger, null),
      );

      PushNotification pushOf(String eventId, {int unread = 1}) =>
          PushNotification(
            devices: _devices,
            roomId: _roomId,
            eventId: eventId,
            counts: PushNotificationCounts(unread: unread),
          );

      int idOf(String eventId) => '${_clientName}_${_roomId}_$eventId'.hashCode;

      test(
        'shows one notification per message, titled with the room',
        () async {
          await push(pushOf(r'$lunch'));
          await push(pushOf(r'$later', unread: 2));

          expect(plugin.active.keys, [idOf(r'$lunch'), idOf(r'$later')]);
          expect(plugin.notifications.map((n) => n.title), [
            'Climbing',
            'Climbing',
          ]);
          expect(plugin.shown, [
            contains('Lunch at noon?'),
            contains('See you there'),
          ]);
          expect(plugin.notifications.map((n) => n.payload), [
            startsWith('$_clientName|$_roomId|\$lunch'),
            startsWith('$_clientName|$_roomId|\$later'),
          ]);
        },
      );

      test(
        'sets the badge to the unread count, and removes it at none',
        () async {
          await push(pushOf(r'$lunch', unread: 3));
          client.oneShot = () async => client.onSync.add(_roomReadSync());
          await push(clearing.copyWithCounts(0));

          expect(badges, ['setBadge {count: 3}', 'removeBadge']);
        },
      );

      test('a read on another device clears every message of the room it '
          'finds among the shown notifications, and no other', () async {
        await push(pushOf(r'$lunch'));
        await push(pushOf(r'$later', unread: 2));
        // Another room's notification, which must stay.
        plugin.active[42] = (
          id: 42,
          title: 'Other',
          body: 'Hi',
          details: null,
          payload: '$_clientName|!other:example.org|\$x',
        );

        client.oneShot = () async => client.onSync.add(_roomReadSync());
        await push(clearing);

        expect(
          plugin.cancelled,
          unorderedEquals([idOf(r'$lunch'), idOf(r'$later')]),
        );
        expect(plugin.active.keys, [42]);
      });

      test('gives the Darwin details for $os, with the message category and '
          'the conversation as thread', () async {
        await push(pushOf(r'$lunch'));

        final details = plugin.notifications.single.details!;
        final darwin = os == 'macos' ? details.macOS : details.iOS;
        expect(darwin?.categoryIdentifier, 'seam.message');
        expect(darwin?.threadIdentifier, '${_clientName}_$_roomId');
      });

      test('gives the generic text the Darwin thread for $os too', () async {
        // A room this device does not know gets the generic text.
        const unknown = '!unknown:example.org';
        client.loadEvent = () => Future.error(StateError('boom'));

        await expectLater(
          push(
            const PushNotification(
              devices: _devices,
              roomId: unknown,
              eventId: r'$lunch',
            ),
          ),
          throwsStateError,
        );

        final details = plugin.notifications.single.details!;
        expect(plugin.notifications.single.body, l10n.openAppToReadMessages);
        final darwin = os == 'macos' ? details.macOS : details.iOS;
        expect(darwin?.threadIdentifier, '${_clientName}_$unknown');
      });
    });
  }
}

extension on PushNotification {
  PushNotification copyWithCounts(int unread) => PushNotification(
    devices: devices,
    roomId: roomId,
    eventId: eventId,
    counts: PushNotificationCounts(unread: unread),
  );
}
