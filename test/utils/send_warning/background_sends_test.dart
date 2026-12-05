// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

// ignore_for_file: depend_on_referenced_packages, implementation_imports

import 'dart:async';
import 'dart:convert';

import 'package:fluffychat/config/setting_keys.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/utils/car_app_bridge.dart';
import 'package:fluffychat/utils/failed_send.dart';
import 'package:fluffychat/utils/notification_background_handler.dart';
import 'package:fluffychat/utils/platform_infos.dart';
import 'package:fluffychat/utils/push_helper.dart';
import 'package:fluffychat/utils/scheduled_messages.dart';
import 'package:fluffychat/utils/send_warning/inbound.dart';
import 'package:fluffychat/utils/send_warning/network_warning.dart';
import 'package:fluffychat/utils/send_warning/send_warnings.dart';
import 'package:flutter/services.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:matrix/matrix.dart';
import 'package:matrix/src/models/timeline_chunk.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../pages/chat_list/chat_list_fakes.dart';
import '../merged_contacts/fake_rooms.dart' show setMergedContacts;

const _imGhost = '@imessage_sal:x';
const _gmGhost = '@gmessages_sal:x';

/// Signed in, as the car app only answers for a client that is.
class _Client extends FakeChatListClient {
  _Client(super.clientName, {required super.database});

  @override
  bool isLogged() => true;
}

/// No notifications are showing, so no summary needs updating.
class _NoNotifications extends FlutterLocalNotificationsPlatform {
  @override
  Future<List<ActiveNotification>> getActiveNotifications() async => [];
}

/// Sends without a screen never wait on the send warnings: a reply from a
/// notification (Android, and through it Android Auto and Google
/// Assistant; iOS; macOS; a Windows toast), Mark as read, a reply from the
/// car app, a retried failed message and a scheduled message sent now. Each
/// is tried on Sal's merged chat in the state the chat page warns about:
/// the next message would go out on Google Messages, and Sal last wrote on
/// iMessage.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late _Client client;
  late FakeChatListRoom imessage;
  late FakeChatListRoom gmessages;
  late L10n l10n;

  /// Sal's message on Google Messages, which the notification is about.
  const notified = r'$!gm:x-0';

  setUp(() async {
    client = await setUpFakeChatList(
      'background sends',
      create: (name, database) => _Client(name, database: database),
    );
    imessage = addFakeChat(client, '!imsg:x', 'Sal', partner: _imGhost);
    addFakeBridge(imessage, bot: '@imessagebot:x', network: 'iMessage');
    gmessages = addFakeChat(client, '!gm:x', 'Sal', partner: _gmGhost);
    addFakeBridge(
      gmessages,
      bot: '@gmessagesbot:x',
      network: 'Google Messages',
    );
    addFakeSpace(client, '!sp-im:x', 'iMessage', ['!imsg:x']);
    addFakeSpace(client, '!sp-gm:x', 'Google Messages', ['!gm:x']);
    // Sal wrote on Google Messages, the user answered there, then Sal
    // wrote on iMessage.
    gmessages.setMessages(
      const ['Lunch Friday?', 'Sure, where?'],
      partner: _gmGhost,
      end: DateTime(2026).subtract(const Duration(hours: 2)),
    );
    imessage.setMessages(const ['Running late'], partner: _imGhost);
    setMergedContacts(client, {
      'c_1': {
        'rooms': ['!imsg:x', '!gm:x'],
        'send_via': '!gm:x',
        'updated': 1,
      },
    });
    imessage.recordTexts = true;
    gmessages.recordTexts = true;
    await AppSettings.store.remove(AppSettings.warnBeforeSendingElsewhere.key);
    l10n = await lookupL10n(const Locale('en'));
    FlutterLocalNotificationsPlatform.instance = _NoNotifications();
  });

  tearDown(() {
    PlatformInfos.debugOperatingSystem = null;
    tearDownFakeChatList(client);
  });

  /// The chat page would ask before sending on Google Messages now.
  Future<void> expectChatPageWouldAsk() async {
    expect(AppSettings.warnBeforeSendingElsewhere.value, isTrue);
    final warning = networkWarningFor(
      networks: [
        SendNetwork(id: '!imsg:x', room: imessage, name: 'iMessage'),
        SendNetwork(id: '!gm:x', room: gmessages, name: 'Google Messages'),
      ],
      target: '!gm:x',
      inbound: await lastInboundMessage([imessage, gmessages]),
      choice: null,
    );
    expect(warning?.theirs.id, '!imsg:x');
  }

  List<String> sentOn(FakeChatListRoom room) => [
    for (final sent in room.sentTexts) sent.text,
  ];

  NotificationResponse reply(String text) => NotificationResponse(
    notificationResponseType:
        NotificationResponseType.selectedNotificationAction,
    actionId: FluffyChatNotificationActions.reply.name,
    input: text,
    payload: FluffyChatPushPayload(
      client.clientName,
      '!gm:x',
      notified,
    ).toString(),
  );

  test('the run counter counts every ask', () async {
    // With the setting off it returns before it needs a screen.
    final before = confirmSendTargetRuns;
    await AppSettings.warnBeforeSendingElsewhere.setItem(false);
    await confirmSendTarget(
      _NoContext(),
      target: '!gm:x',
      name: 'Sal',
      roomOf: client.getRoomById,
      switchNetwork: (_) {},
    );
    expect(confirmSendTargetRuns, before + 1);
  });

  for (final (platform, how) in [
    ('android', 'as Android Auto and Google Assistant reply through it'),
    ('ios', 'from its text action'),
    ('macos', 'from its text action'),
  ]) {
    test('$platform: a notification reply, $how, goes out at once in the '
        'notified chat without asking', () async {
      PlatformInfos.debugOperatingSystem = platform;
      await expectChatPageWouldAsk();
      final runs = confirmSendTargetRuns;
      await notificationTap(reply('On my way'), clients: [client], l10n: l10n);
      expect(sentOn(gmessages), ['On my way']);
      expect(sentOn(imessage), isEmpty);
      expect(confirmSendTargetRuns, runs);
    });
  }

  testWidgets('with the app open, a notification reply sends and no dialog '
      'opens', (tester) async {
    PlatformInfos.debugOperatingSystem = 'android';
    await tester.runAsync(expectChatPageWouldAsk);
    final router = GoRouter(
      routes: [
        GoRoute(
          path: '/',
          builder: (_, _) => const Scaffold(body: Text('chat list')),
        ),
        GoRoute(
          path: '/rooms/:roomid',
          builder: (_, state) =>
              Scaffold(body: Text('chat ${state.pathParameters['roomid']}')),
        ),
      ],
    );
    await tester.pumpWidget(MaterialApp.router(routerConfig: router));
    final runs = confirmSendTargetRuns;
    await tester.runAsync(
      () => notificationTap(
        reply('On my way'),
        clients: [client],
        router: router,
        l10n: l10n,
      ),
    );
    await tester.pumpAndSettle();
    expect(sentOn(gmessages), ['On my way']);
    expect(find.byType(Dialog), findsNothing);
    expect(find.byType(AlertDialog), findsNothing);
    expect(confirmSendTargetRuns, runs);
  });

  group('Windows toast', () {
    final payload = FluffyChatPushPayload(
      'background sends',
      '!gm:x',
      notified,
    ).toString();

    NotificationResponse button(
      FluffyChatNotificationActions action, {
      Map<String, Object?> data = const {},
    }) {
      final arguments = windowsNotificationActionArguments(action, payload);
      return NotificationResponse(
        notificationResponseType:
            NotificationResponseType.selectedNotificationAction,
        actionId: arguments,
        payload: arguments,
        data: data,
      );
    }

    test(
      'a reply typed in the toast goes out at once without asking',
      () async {
        PlatformInfos.debugOperatingSystem = 'windows';
        await expectChatPageWouldAsk();
        final runs = confirmSendTargetRuns;
        await notificationTap(
          button(
            FluffyChatNotificationActions.reply,
            data: {windowsReplyInputId: 'On my way'},
          ),
          clients: [client],
          l10n: l10n,
        );
        expect(sentOn(gmessages), ['On my way']);
        expect(confirmSendTargetRuns, runs);
      },
    );

    test('Mark as read marks it read at once and sends nothing', () async {
      PlatformInfos.debugOperatingSystem = 'windows';
      final runs = confirmSendTargetRuns;
      await notificationTap(
        button(FluffyChatNotificationActions.markAsRead),
        clients: [client],
        l10n: l10n,
      );
      expect(gmessages.readMarkers, [notified]);
      expect(sentOn(gmessages), isEmpty);
      expect(sentOn(imessage), isEmpty);
      expect(confirmSendTargetRuns, runs);
    });
  });

  test('a reply from the car app goes out at once without asking', () async {
    PlatformInfos.debugOperatingSystem = 'android';
    await expectChatPageWouldAsk();
    CarAppBridge.attach([client]);
    final runs = confirmSendTargetRuns;
    // As SeamCarAppService hands the car's voice reply over.
    final answered = Completer<ByteData?>();
    await TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .handlePlatformMessage(
          'chat.fluffy.fluffychat/car',
          const StandardMethodCodec().encodeMethodCall(
            MethodCall('reply', {
              'client': client.clientName,
              'id': 'contact_c_1',
              'text': 'On my way',
            }),
          ),
          answered.complete,
        );
    expect(await answered.future, isNotNull);
    // The car answers the chat Sal last wrote in.
    expect(sentOn(imessage), ['On my way']);
    expect(confirmSendTargetRuns, runs);
  });

  test(
    'a failed message tried again goes out at once without asking',
    () async {
      await expectChatPageWouldAsk();
      final failed = Event(
        content: {'msgtype': MessageTypes.Text, 'body': 'Running late too'},
        type: EventTypes.Message,
        eventId: 'txn-1',
        senderId: client.userID!,
        originServerTs: DateTime(2026),
        status: EventStatus.error,
        room: gmessages,
      );
      final runs = confirmSendTargetRuns;
      FailedSend.retry(
        failed,
        Timeline(
          room: gmessages,
          chunk: TimelineChunk(events: [failed]),
        ),
      );
      // FailedSend.retry does not hand back its send, and before sending it
      // reads the message from the database, which in tests is SQLite on a
      // background isolate: its answer can come after any number of event
      // loop turns. So this waits for the send itself, for a bounded time.
      final deadline = DateTime.now().add(const Duration(seconds: 5));
      while (sentOn(gmessages).isEmpty && DateTime.now().isBefore(deadline)) {
        await Future<void>.delayed(const Duration(milliseconds: 5));
      }
      expect(sentOn(gmessages), ['Running late too']);
      expect(confirmSendTargetRuns, runs);
    },
  );

  test('a scheduled message sent now goes to the server at once without '
      'asking', () async {
    await expectChatPageWouldAsk();
    final requests = <http.Request>[];
    client
      ..homeserver = Uri.parse('https://x.example')
      ..accessToken = 'token'
      ..httpClient = MockClient((request) async {
        requests.add(request);
        return http.Response('{}', 200);
      });
    final runs = confirmSendTargetRuns;
    await client.sendScheduledMessageNow(
      await SharedPreferences.getInstance(),
      'delay-1',
    );
    expect(requests.single.url.path, endsWith('/delayed_events/delay-1'));
    expect(jsonDecode(requests.single.body), {'action': 'send'});
    expect(confirmSendTargetRuns, runs);
  });
}

/// A context for a call that never reads it.
class _NoContext implements BuildContext {
  @override
  bool get mounted => false;

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnsupportedError('${invocation.memberName}');
}
