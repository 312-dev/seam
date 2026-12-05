// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

// ignore_for_file: depend_on_referenced_packages

import 'dart:async';

import 'package:fake_async/fake_async.dart';
import 'package:fluffychat/utils/logcat_mirror.dart';
import 'package:fluffychat/utils/notification_background_handler.dart';
import 'package:fluffychat/utils/push_helper.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:matrix/matrix.dart';

import '../pages/chat_list/chat_list_fakes.dart';

/// The notifications showing; none unless a test adds some.
class _ActiveNotifications extends FlutterLocalNotificationsPlatform {
  final active = <ActiveNotification>[];

  @override
  Future<List<ActiveNotification>> getActiveNotifications() async => active;
}

const _windowManager = MethodChannel('window_manager');

/// Records where a tap sends the app instead of building pages.
class _RecordingRouter extends GoRouter {
  final gone = <String>[];

  _RecordingRouter()
    : super.routingConfig(
        routingConfig: ValueNotifier(
          RoutingConfig(
            routes: [GoRoute(path: '/', builder: (_, _) => const SizedBox())],
          ),
        ),
      );

  @override
  void go(String location, {Object? extra}) => gone.add(location);
}

/// A tap on a notification that does not open its chat must name, in a
/// release build's logcat, the step it stopped at.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late FakeChatListClient client;
  late _RecordingRouter router;
  late _ActiveNotifications notifications;
  final mirrored = <(int, String, String)>[];
  late void Function(int, String, String) writer;
  LogCallback? onLog;

  setUp(() async {
    client = await setUpFakeChatList('notification tap trace');
    addFakeChat(client, '!chat:x', 'Chat', partner: '@friend:x');
    notifications = _ActiveNotifications();
    FlutterLocalNotificationsPlatform.instance = notifications;
    router = _RecordingRouter();
    mirrored.clear();
    // What a release build writes to logcat: LogcatMirror is not installed
    // in debug builds, so it is wired up here by hand.
    writer = LogcatMirror.writer;
    LogcatMirror.writer = (priority, tag, line) =>
        mirrored.add((priority, tag, line));
    onLog = Logs().onLog;
    Logs().onLog = LogcatMirror.handle;
    // On Windows, which runs these tests here, a tap also brings the window
    // forward.
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          _windowManager,
          (call) async => call.method.startsWith('is') ? false : null,
        );
  });

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(_windowManager, null);
    Logs().onLog = onLog;
    LogcatMirror.writer = writer;
    tearDownFakeChatList(client);
  });

  /// The Seam logcat lines of the tap, info (4) and warning (5) only.
  List<String> tapLines() => [
    for (final (priority, tag, line) in mirrored)
      if (tag == 'Seam' && line.contains('Notification tap'))
        '${priority == 5 ? 'W' : 'I'} ${line.substring(line.indexOf('Notification tap'))}',
  ];

  NotificationResponse tap(String? roomId) => NotificationResponse(
    notificationResponseType: NotificationResponseType.selectedNotification,
    payload: roomId == null
        ? null
        : FluffyChatPushPayload(
            client.clientName,
            roomId,
            r'$event',
          ).toString(),
  );

  test('a tap on a message logs each step and where it goes', () async {
    await notificationTap(tap('!chat:x'), clients: [client], router: router);
    expect(router.gone, [
      '/rooms/!chat:x?client=notification tap trace&event=%24event',
    ]);
    expect(tapLines(), [
      startsWith(
        'I Notification tap: selectedNotification for client '
        'notification tap trace, room !chat:x',
      ),
      startsWith('I Notification tap: lookupL10n done in'),
      startsWith('I Notification tap: roomsLoading done in'),
      startsWith('I Notification tap: accountDataLoading done in'),
      startsWith(
        'I Notification tap: go from nowhere to /rooms/!chat:x?client=',
      ),
    ]);
  });

  /// A tap on the group summary, which is posted without a payload under
  /// the ID of its client's name (see updateSummaryNotification).
  NotificationResponse tapSummary() => NotificationResponse(
    notificationResponseType: NotificationResponseType.selectedNotification,
    id: client.clientName.hashCode,
  );

  /// The notification of a message in [roomId], in the summary's group.
  ActiveNotification shown(String roomId) => ActiveNotification(
    id: '${client.clientName}_$roomId'.hashCode,
    groupKey: client.clientName,
    payload: FluffyChatPushPayload(
      client.clientName,
      roomId,
      r'$event',
    ).toString(),
  );

  test('a tap on the group summary of one chat opens that chat', () async {
    notifications.active.add(shown('!chat:x'));
    await notificationTap(tapSummary(), clients: [client], router: router);
    expect(router.gone, [
      '/rooms/!chat:x?client=notification tap trace&event=%24event',
    ]);
  });

  test(
    'a tap on the group summary of several chats opens the chat list',
    () async {
      addFakeChat(client, '!other:x', 'Other', partner: '@other:x');
      notifications.active.addAll([shown('!chat:x'), shown('!other:x')]);
      await notificationTap(tapSummary(), clients: [client], router: router);
      expect(router.gone, ['/rooms']);
    },
  );

  // A main window recreated to take the engine back from a chat bubble keeps
  // the intent of the notification that opened a chat, so its launch
  // details name that notification again.
  test(
    'the launch details of a notification a tap opened open nothing',
    () async {
      await notificationTap(tap('!chat:x'), clients: [client], router: router);
      expect(
        launchResponseToOpen(
          NotificationAppLaunchDetails(
            true,
            notificationResponse: tap('!chat:x'),
          ),
        ),
        isNull,
      );
    },
  );

  test('the notification that launched the window is opened once', () async {
    addFakeChat(client, '!launch:x', 'Launch', partner: '@launch:x');
    final details = NotificationAppLaunchDetails(
      true,
      notificationResponse: tap('!launch:x'),
    );
    final response = launchResponseToOpen(details);
    expect(response?.payload, tap('!launch:x').payload);
    await notificationTap(response!, clients: [client], router: router);
    expect(launchResponseToOpen(details), isNull);
  });

  test('a window not launched by a notification opens nothing', () {
    expect(
      launchResponseToOpen(const NotificationAppLaunchDetails(false)),
      isNull,
    );
    expect(launchResponseToOpen(null), isNull);
  });

  test('a tap whose rooms never finish loading names that step', () {
    fakeAsync((async) {
      client.roomsLoading = Completer<void>().future;
      unawaited(
        notificationTap(tap('!chat:x'), clients: [client], router: router),
      );
      async.elapse(const Duration(seconds: 6));
      expect(router.gone, isEmpty);
      expect(
        tapLines().last,
        'W Notification tap: roomsLoading still running after 5 s',
      );
    });
  });

  test('a tap for a room not synced yet names the wait and its timeout', () {
    fakeAsync((async) {
      Object? error;
      notificationTap(
        tap('!unknown:x'),
        clients: [client],
        router: router,
      ).catchError((Object e) {
        error = e;
      });
      async.elapse(const Duration(seconds: 6));
      expect(
        tapLines().last,
        'W Notification tap: waitForRoomInSync still running after 5 s',
      );
      async.elapse(const Duration(seconds: 30));
      expect(error, isA<TimeoutException>());
      expect(
        tapLines().last,
        startsWith('W Notification tap: waitForRoomInSync failed after'),
      );
      expect(router.gone, isEmpty);
    });
  });
}
