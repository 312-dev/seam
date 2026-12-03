// SPDX-FileCopyrightText: 2019-Present Christian Kußowski
// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:convert';
import 'dart:isolate';
import 'dart:ui';

import 'package:collection/collection.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/utils/client_manager.dart';
import 'package:fluffychat/utils/init_with_restore.dart';
import 'package:fluffychat/utils/logcat_mirror.dart';
import 'package:fluffychat/utils/mention_brackets.dart';
import 'package:fluffychat/utils/merged_contacts/send_router.dart';
import 'package:fluffychat/utils/platform_infos.dart';
import 'package:fluffychat/utils/push_helper.dart';
import 'package:fluffychat/utils/step_trace.dart';
import 'package:fluffychat/utils/windows_shell.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_vodozemac/flutter_vodozemac.dart' as vod;
import 'package:go_router/go_router.dart';
import 'package:matrix/matrix.dart';

import '../config/app_config.dart';
import '../config/setting_keys.dart';

bool _vodInitialized = false;

extension NotificationResponseJson on NotificationResponse {
  String toJsonString() => jsonEncode({
    'type': notificationResponseType.name,
    'id': id,
    'actionId': actionId,
    'input': input,
    'payload': payload,
    'data': data,
  });

  static NotificationResponse fromJsonString(String jsonString) {
    final json = jsonDecode(jsonString) as Map<String, Object?>;
    return NotificationResponse(
      notificationResponseType: NotificationResponseType.values.singleWhere(
        (t) => t.name == json['type'],
      ),
      id: json['id'] as int?,
      actionId: json['actionId'] as String?,
      input: json['input'] as String?,
      payload: json['payload'] as String?,
      data: json['data'] as Map<String, dynamic>,
    );
  }
}

Future<void> waitForPushIsolateDone() async {
  if (IsolateNameServer.lookupPortByName(AppConfig.pushIsolatePortName) !=
      null) {
    Logs().i('Wait for Push Isolate to be done...');
    await Future.delayed(const Duration(milliseconds: 300));
  }
}

/// The port of the app's own isolate, which handles a notification button
/// itself when it is there, or null when it is not.
///
/// With [wait] the app's isolate is given [timeout] to appear. That is for
/// iOS, where a button pressed while the app is not running launches the
/// process, and the app's isolate starts beside the one the button is
/// handled in: a client made here would open the account's database at the
/// same moment as the app's, whose start then fails on the locked database
/// and clears the session.
@visibleForTesting
Future<SendPort?> mainIsolatePort({
  required bool wait,
  Duration timeout = const Duration(seconds: 10),
  Duration interval = const Duration(milliseconds: 50),
}) async {
  final deadline = DateTime.now().add(timeout);
  while (true) {
    final port = IsolateNameServer.lookupPortByName(
      AppConfig.mainIsolatePortName,
    );
    if (port != null || !wait || !DateTime.now().isBefore(deadline)) {
      return port;
    }
    await Future<void>.delayed(interval);
  }
}

@pragma('vm:entry-point')
Future<void> notificationTapBackground(
  NotificationResponse notificationResponse,
) async {
  // An isolate of its own, so its log lines need their own mirror.
  LogcatMirror.install();
  final sendPort = await mainIsolatePort(wait: PlatformInfos.isIOS);
  if (sendPort != null) {
    sendPort.send(notificationResponse.toJsonString());
    Logs().i('Notification tap sent to main isolate!');
    return;
  }
  Logs().i(
    'Main isolate no up - Create temporary client for notification tap intend!',
  );

  final pushIsolateReceivePort = ReceivePort();
  IsolateNameServer.registerPortWithName(
    pushIsolateReceivePort.sendPort,
    AppConfig.pushIsolatePortName,
  );

  if (!_vodInitialized) {
    await vod.init();
    _vodInitialized = true;
  }
  final store = await AppSettings.init();

  final payload = FluffyChatPushPayload.fromString(
    notificationResponse.payload ?? '',
  );
  final clientName = payload.clientName;
  final client = clientName == null
      ? (await ClientManager.getClients(store: store, initialize: false)).first
      : (await ClientManager.createClient(clientName, store));
  await initClientForNotificationTap(client);

  if (!client.isLogged()) {
    throw Exception('Notification tab in background but not logged in!');
  }
  try {
    await notificationTap(notificationResponse, clients: [client]);
  } finally {
    await client.dispose(closeDatabase: false);
    pushIsolateReceivePort.sendPort.send('DONE');
    IsolateNameServer.removePortNameMapping(AppConfig.pushIsolatePortName);
  }
  return;
}

/// Starts [client], the one a notification action in its own isolate works
/// with, on the database the app's isolate shares.
///
/// With the restore the app's own start uses: the SDK ends a failed init by
/// clearing the session in that shared database, and the restore puts it
/// back from the backup. Its notification ("session restored" or "lost")
/// goes through [notify] as in the app: `ClientManager.sendInitNotification`
/// in this short-lived isolate sets the plugin up with no tap handlers of
/// its own, and does not touch the background handler the app registered, so
/// it is safe here and the user still hears of a lost session.
@visibleForTesting
Future<void> initClientForNotificationTap(
  Client client, {
  SessionBackupStorage? storage,
  Future<void> Function(String title, String body)? notify,
}) async {
  await client.abortSync();
  await client.initWithRestore(storage: storage, notify: notify);
}

/// Packs a notification action with its payload into a Windows toast
/// button's arguments, which is the only value Windows hands back on click.
/// The copy code button carries its [code] after the action's name.
String windowsNotificationActionArguments(
  FluffyChatNotificationActions action,
  String payload, {
  String? code,
}) => '${action.name}${code == null ? '' : ':$code'}#$payload';

/// The key of [NotificationResponse.data] that holds the code a Windows copy
/// code button carries, see [unpackWindowsResponse].
const windowsCopyCodeKey = 'code';

/// The input id of the reply box on Windows toasts.
const windowsReplyInputId = 'reply';

/// Windows reports a toast button's arguments as both the action ID and the
/// payload, and typed text in [NotificationResponse.data], so unpack them into
/// the shape the other platforms report.
///
/// A click on the toast body also arrives as an action, because the plugin
/// takes any launch arguments to mean a button, and the toast's own launch
/// arguments are its payload. Button arguments always contain `#`, so
/// arguments without one are a body click. A code a button carries goes to
/// [windowsCopyCodeKey] in the data.
@visibleForTesting
NotificationResponse unpackWindowsResponse(NotificationResponse response) {
  final arguments = response.actionId;
  if (response.notificationResponseType !=
          NotificationResponseType.selectedNotificationAction ||
      arguments == null) {
    return response;
  }
  if (!arguments.contains('#')) {
    return NotificationResponse(
      notificationResponseType: NotificationResponseType.selectedNotification,
      id: response.id,
      payload: arguments,
      data: response.data,
    );
  }
  final separator = arguments.indexOf('#');
  final action = arguments.substring(0, separator);
  final codeSeparator = action.indexOf(':');
  return NotificationResponse(
    notificationResponseType: response.notificationResponseType,
    id: response.id,
    actionId: codeSeparator == -1 ? action : action.substring(0, codeSeparator),
    payload: arguments.substring(separator + 1),
    input: response.data[windowsReplyInputId] as String? ?? response.input,
    data: codeSeparator == -1
        ? response.data
        : {
            ...response.data,
            windowsCopyCodeKey: action.substring(codeSeparator + 1),
          },
  );
}

/// The notifications [notificationTap] has opened, by [_responseKey].
final _openedNotifications = <String>{};

String _responseKey(NotificationResponse response) =>
    '${response.id}|${response.actionId}|${response.payload}';

/// The response of the notification that launched the main window, from
/// [details], when there is one to open.
///
/// A main window recreated to take the engine back from a chat bubble keeps
/// the intent of the notification it last opened, so its launch details
/// name that notification again: one already opened is not opened again.
NotificationResponse? launchResponseToOpen(
  NotificationAppLaunchDetails? details,
) {
  if (details == null || !details.didNotificationLaunchApp) return null;
  final response = details.notificationResponse;
  if (response == null) return null;
  if (_openedNotifications.contains(_responseKey(response))) return null;
  return response;
}

Future<void> notificationTap(
  NotificationResponse response, {
  GoRouter? router,
  required List<Client> clients,
  L10n? l10n,
}) async {
  _openedNotifications.add(_responseKey(response));
  final notificationResponse = PlatformInfos.isWindows
      ? unpackWindowsResponse(response)
      : response;
  final payload = FluffyChatPushPayload.fromString(
    notificationResponse.payload ?? '',
  );
  // Each step goes to the log at info level, which release builds keep, so
  // a tap that does not open its chat names the step it stopped at.
  final trace = StepTrace('Notification tap')
    ..note(
      '${notificationResponse.notificationResponseType.name} for client '
      '${payload.clientName}, room ${payload.roomId}',
    );
  final client =
      clients.firstWhereOrNull(
        (client) => client.clientName == payload.clientName,
      ) ??
      // The group summary has no payload; its ID is the hash of its
      // client's name (see updateSummaryNotification).
      clients.firstWhereOrNull(
        (client) => client.clientName.hashCode == notificationResponse.id,
      ) ??
      clients.first;

  updateSummaryNotification(
    flutterLocalNotificationsPlugin: FlutterLocalNotificationsPlugin(),
    clientName: client.clientName,
    l10n: await trace.step(
      'lookupL10n',
      () => lookupL10n(PlatformDispatcher.instance.locale),
    ),
  );

  switch (notificationResponse.notificationResponseType) {
    case NotificationResponseType.selectedNotification:
      if (router == null) {
        trace.note('ignored in background mode');
        return;
      }
      var target = payload;
      if (target.roomId == null) {
        // The group summary, posted without a payload: it opens the one
        // chat it stands for, or else the chat list.
        final only = await trace.step(
          'summarizedConversation',
          () => summarizedConversation(
            flutterLocalNotificationsPlugin: FlutterLocalNotificationsPlugin(),
            clientName: client.clientName,
          ),
        );
        if (only == null) {
          trace.note('go to the chat list');
          router.go('/rooms');
          return;
        }
        target = only;
      }
      final roomId = target.roomId!;
      await trace.step('roomsLoading', () async {
        await client.roomsLoading;
      });
      await trace.step('accountDataLoading', () async {
        await client.accountDataLoading;
      });
      if (client.getRoomById(roomId) == null) {
        await trace.step(
          'waitForRoomInSync',
          () => client
              .waitForRoomInSync(roomId)
              .timeout(const Duration(seconds: 30)),
        );
      }
      final route = _notificationRoute(client, roomId, target.eventId);
      final current = router.routerDelegate.currentConfiguration;
      trace.note(
        'go from ${current.isEmpty ? 'nowhere' : current.uri} to $route',
      );
      router.go(route);
      // Closing the window only hides it to the tray, and the toast does not
      // bring it back by itself.
      if (PlatformInfos.isWindows) await WindowsDesktop.showWindow();
    case NotificationResponseType.selectedNotificationAction:
      final actionType = FluffyChatNotificationActions.values.singleWhereOrNull(
        (action) => action.name == notificationResponse.actionId,
      );
      if (actionType == null) {
        throw Exception('Selected notification with action but no action ID');
      }
      final roomId = payload.roomId;
      if (roomId == null) {
        throw Exception('Selected notification with action but no payload');
      }
      await client.roomsLoading;
      await client.accountDataLoading;
      await client.userDeviceKeysLoading;
      final room = client.getRoomById(roomId);
      if (room == null) {
        throw Exception(
          'Selected notification with action but unknown room $roomId',
        );
      }
      switch (actionType) {
        case FluffyChatNotificationActions.markAsRead:
          await _markRead(room, payload.eventId);
        case FluffyChatNotificationActions.copyCode:
          // On Android the plugin copied the code before the action got here
          // (see AndroidNotificationAction.clipboardText); a Windows toast
          // hands it over in the data, and an iOS or macOS notification in
          // its payload.
          final code =
              notificationResponse.data[windowsCopyCodeKey] ?? payload.code;
          if (code is String) {
            await Clipboard.setData(ClipboardData(text: code));
          }
          await _markRead(room, payload.eventId);
        case FluffyChatNotificationActions.reply:
          final input = notificationResponse.input;
          if (input == null || input.isEmpty) {
            throw Exception(
              'Selected notification with reply action but without input',
            );
          }

          // An inline reply answers the notified message, so it goes to that
          // message's room even when the room is part of a merged contact
          // that sends elsewhere by default. It goes out at once: with no
          // screen to ask on, the send warnings are not asked (see
          // confirmSendTarget).
          final target = SendRouter.single(
            roomId,
          ).route(SendAction.reply, eventRoomId: roomId);
          await (client.getRoomById(target) ?? room).sendTextWithMentions(
            input,
            parseCommands: false,
            displayPendingEvent: false,
          );
        case FluffyChatNotificationActions.mute:
          await room.setPushRuleState(PushRuleState.mentionsOnly);
        case FluffyChatNotificationActions.open:
          router?.go(_notificationRoute(client, roomId, payload.eventId));
      }
    case NotificationResponseType.notificationDismissed:
      return;
  }
}

/// Moves [room]'s read marker to the notified event [eventId], or to the
/// newest event when the notification named none.
Future<void> _markRead(Room room, String? eventId) {
  final target = eventId ?? room.lastEvent!.eventId;
  return room.setReadMarker(
    target,
    mRead: target,
    public: AppSettings.sendPublicReadReceipts.value,
  );
}

enum FluffyChatNotificationActions {
  markAsRead,
  reply,
  mute,
  open,

  /// Copies the one-time code of the notified message and marks it read.
  copyCode,
}

/// The chat a notification belongs to, scrolled to the notified message.
String _notificationRoute(Client client, String roomId, String? eventId) {
  final event = eventId == null || eventId.isEmpty
      ? ''
      : '&event=${Uri.encodeQueryComponent(eventId)}';
  return '/rooms/$roomId?client=${client.clientName}$event';
}
