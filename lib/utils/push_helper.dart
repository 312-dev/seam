// SPDX-FileCopyrightText: 2019-Present Christian Kußowski
// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';
import 'dart:io';
import 'dart:ui';

import 'package:collection/collection.dart';
import 'package:fluffychat/config/app_config.dart';
import 'package:fluffychat/config/setting_keys.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/utils/android_bubble.dart';
import 'package:fluffychat/utils/android_conversation_notifications.dart';
import 'package:fluffychat/utils/backfill_alert.dart';
import 'package:fluffychat/utils/chat_categories/category_list.dart';
import 'package:fluffychat/utils/chat_categories/category_rules.dart';
import 'package:fluffychat/utils/client_manager.dart';
import 'package:fluffychat/utils/conversation_shortcut_icon.dart';
import 'package:fluffychat/utils/fallback_avatar_image.dart';
import 'package:fluffychat/utils/matrix_features.dart';
import 'package:fluffychat/utils/matrix_sdk_extensions/matrix_locals.dart';
import 'package:fluffychat/utils/merged_contacts/conversation.dart';
import 'package:fluffychat/utils/merged_contacts/merged_contact.dart';
import 'package:fluffychat/utils/merged_contacts/person_photo.dart';
import 'package:fluffychat/utils/merged_contacts/store.dart';
import 'package:fluffychat/utils/notification_avatar_extension.dart';
import 'package:fluffychat/utils/notification_background_handler.dart';
import 'package:fluffychat/utils/notification_body.dart';
import 'package:fluffychat/utils/notification_media.dart';
import 'package:fluffychat/utils/notification_snooze.dart';
import 'package:fluffychat/utils/one_time_code.dart';
import 'package:fluffychat/utils/platform_infos.dart';
import 'package:fluffychat/utils/push_fallback.dart';
import 'package:fluffychat/utils/room_kind.dart';
import 'package:fluffychat/utils/session_token_refresh.dart';
import 'package:fluffychat/utils/start_push_foreground_service.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_new_badger/flutter_new_badger.dart';
import 'package:http/http.dart' as http;
import 'package:material_ui/material_ui.dart';
import 'package:matrix/matrix.dart' hide Result;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:synchronized/synchronized.dart';

final Map<String, DateTime> lastReceivedPushNotification = {};

final _pushLock = Lock();

/// How long a push may take before its notification goes out without the
/// message.
@visibleForTesting
Duration pushTimeout = const Duration(seconds: 30);

/// Reads back the messaging style of the notification [id] while it shows,
/// to add the next message to it. Android only: null elsewhere, and when
/// the notification is not showing. Tests swap in their own notification
/// shade.
@visibleForTesting
Future<MessagingStyleInformation?> Function(int id) shownMessagingStyle =
    (id) async => PlatformInfos.isAndroid
    ? await AndroidFlutterLocalNotificationsPlugin()
          .getActiveNotificationMessagingStyle(id: id)
    : null;

/// [style], read back from the notification showing, with its people's
/// pictures. Android hands back a person's picture only when it is a
/// resource or a content URI, so the pictures given as bytes come back as
/// none and a repost would show every earlier line, and the user, without
/// one. Each gets the picture the first post gave it: the user's own, the
/// person's in a one-to-one chat ([personPictureBytes]), else the
/// member's, or their initials.
Future<MessagingStyleInformation?> _withPictures(
  MessagingStyleInformation? style, {
  required Room room,
  required String? ownUserId,
  required Uint8List? ownPicture,
  required String sender,
  required Uint8List? senderPicture,
  required Future<Uint8List?> Function(Uri? uri) picture,
}) async {
  if (style == null) return null;
  final pictures = <String?, Uint8List?>{
    ownUserId: ownPicture,
    if (sender.isNotEmpty) sender: senderPicture,
  };
  Future<Person?> withPicture(Person? person) async {
    if (person == null || person.icon != null) return person;
    final key = person.key;
    final Uint8List? bytes;
    if (pictures.containsKey(key)) {
      bytes = pictures[key];
    } else {
      bytes = pictures[key] =
          (room.isOneToOne || key == null
              ? await personPictureBytes(room, picture)
              : await picture(
                  room.unsafeGetUserFromMemoryOrFallback(key).avatarUrl,
                )) ??
          await renderFallbackAvatar(person.name ?? key ?? '');
    }
    if (bytes == null) return person;
    return Person(
      bot: person.bot,
      icon: ByteArrayAndroidIcon(bytes),
      important: person.important,
      key: person.key,
      name: person.name,
      uri: person.uri,
    );
  }

  return MessagingStyleInformation(
    (await withPicture(style.person))!,
    conversationTitle: style.conversationTitle,
    groupConversation: style.groupConversation,
    messages: [
      for (final message in style.messages ?? const <Message>[])
        Message(
          message.text,
          message.timestamp,
          await withPicture(message.person),
          dataMimeType: message.dataMimeType,
          dataUri: message.dataUri,
        ),
    ],
  );
}

/// What `_tryPushHelper` has learned about a push, for the failure handling
/// in [pushHelper].
class _PushProgress {
  /// The push carried no event to show: it only asked to clear notifications.
  bool isClearing = false;

  /// The step running when the push failed or ran out of time.
  PushStep step = PushStep.loadClient;

  /// The push's account, once known.
  Client? client;

  /// Set once the push failed or ran out of time. One that ran out of time
  /// goes on in the background, but leaves its message to the stand-in's
  /// retry, so the two never show side by side.
  bool abandoned = false;

  /// Set as the message's notification goes out, after which no stand-in
  /// does.
  bool shown = false;
}

/// The notifications shown without their message, retried after the next
/// sync that works.
final pushRetries = PushRetries(_retryPush);

Future<void> pushHelper(
  PushNotification notification, {
  List<Client>? clients,
  L10n? l10n,
  String? activeRoomId,
  required FlutterLocalNotificationsPlugin flutterLocalNotificationsPlugin,
}) async {
  final strings = l10n ?? await lookupL10n(PlatformDispatcher.instance.locale);
  if (clients != null) {
    await pushRetries.watch(clients, flutterLocalNotificationsPlugin);
  }
  // The accounts with notifications waiting from before this push, which
  // a sync after it may retry.
  final waiting = {
    for (final client in clients ?? const <Client>[])
      if (pushRetries.isWaiting(client.clientName)) client.clientName,
  };

  final progress = _PushProgress();
  try {
    await _pushLock.synchronized(
      () => _tryPushHelper(
        notification,
        clients: clients,
        l10n: strings,
        activeRoomId: activeRoomId,
        flutterLocalNotificationsPlugin: flutterLocalNotificationsPlugin,
        progress: progress,
      ).timeout(pushTimeout),
    );
    // Only the app's own clients sync again, and wait for it.
    if (clients != null) await _retryWaiting(progress.client, waiting);
  } catch (e, s) {
    if (e.toString() == 'Exception: Client is not logged in.') {
      Logs().w('Ignore push notification, when not logged in', e);
      return;
    }
    // The event was redacted or is out of reach: nothing to show.
    if (e.toString() ==
        'Exception: Unable to find event for this push notification!') {
      Logs().w('Ignore push notification for unavailable event', e);
      return;
    }
    progress.abandoned = true;
    if (PlatformInfos.isAndroid &&
        e is! TimeoutException &&
        e is! IOException &&
        e is! http.ClientException &&
        e is! MatrixException) {
      Logs().e('Push Helper has crashed! Writing into temporary file...', e, s);
      final store = await SharedPreferences.getInstance();
      await store.setStringList(AppConfig.pushHelperCrashReportKey, [
        e.toString(),
        s.toString(),
      ]);
    }

    // A clearing push has no message to stand in for, and a message that
    // went out needs none.
    if (notification.roomId != null &&
        !progress.isClearing &&
        !progress.shown) {
      // Under the lock, as it may update the conversation's notification.
      await _pushLock.synchronized(
        () => _showWithoutMessage(
          notification,
          error: e,
          step: progress.step,
          client: progress.client,
          // A client made for this push alone never syncs again.
          retry: clients != null,
          l10n: strings,
          flutterLocalNotificationsPlugin: flutterLocalNotificationsPlugin,
        ),
      );
    }
    rethrow;
  } finally {
    if (!_pushLock.locked) ForegroundServices.stopService('background_push');
  }
}

Future<void> _tryPushHelper(
  PushNotification notification, {
  List<Client>? clients,
  L10n? l10n,
  String? activeRoomId,
  required FlutterLocalNotificationsPlugin flutterLocalNotificationsPlugin,
  required _PushProgress progress,
}) async {
  final isBackgroundMessage = clients == null;
  Logs().v(
    'Push helper has been started (background=$isBackgroundMessage).',
    // The full payload is only useful while debugging, and serializing it
    // on every push costs time on the UI isolate in release builds.
    kDebugMode ? notification.toJson() : null,
  );

  final clientName = notification.clientName;
  final store = await AppSettings.init();

  final client = clientName == null
      ? (clients?.first ??
            (await ClientManager.getClients(
              initialize: false,
              store: store,
            )).first)
      : (clients?.firstWhereOrNull(
              (client) => client.clientName == clientName,
            ) ??
            await ClientManager.createClient(clientName, store));

  progress.client = client;
  lastReceivedPushNotification[client.clientName] = DateTime.now();

  l10n ??= await L10n.delegate.load(PlatformDispatcher.instance.locale);

  // A client that is not running holds an access token that may have
  // expired, which the SDK does not notice by itself.
  if (clients == null) {
    progress.step = PushStep.tokenRefresh;
    await refreshExpiredStoredToken(client);
  }

  Logs().v('Load event...');
  final event = await _fetchPushEvent(client, notification, progress);
  progress.step = PushStep.show;

  updateAppBadge(notification.counts?.unread ?? 0);

  if (event == null) {
    Logs().v('Notification is a clearing indicator.');
    progress.isClearing = true;
    if (client.syncPending) return;
    // With a bubble open, its notification must outlive the clearing: the
    // per-room path below skips it.
    if (clients?.length == 1 &&
        (notification.counts?.unread == 0) &&
        AndroidBubble.notificationId == null) {
      await flutterLocalNotificationsPlugin.cancelAll();
    } else {
      // Make sure client is fully loaded and synced before dismiss notifications:
      await client.roomsLoading;
      await client
          .oneShotSync()
          .timeout(const Duration(seconds: 8))
          .catchError((_) => null);
      // Without a completed sync there is nothing to clear from; the next
      // sync clears the notifications of rooms read elsewhere.
      final syncUpdate = client.onSync.value;
      if (syncUpdate == null) {
        Logs().i('Push helper: sync did not complete, nothing to clear.');
        return;
      }
      await cancelNotificationsOnSync(
        syncUpdate,
        clientName!,
        client.userID!,
        l10n,
        flutterLocalNotificationsPlugin,
        client: client,
      );
    }
    return;
  }

  Logs().v('Push helper got notification event of type ${event.type}.');

  if (notificationsSnoozedUntil != null) {
    Logs().i('Push helper: notifications are snoozed.');
    return;
  }

  if (!client.pushruleEvaluator.match(event).notify) {
    Logs().i('Push helper: filtered by client-side push rules.');
    return;
  }

  // Waits for the merged contacts too, which decide below whether this room
  // is on screen and which conversation it belongs to.
  await MergedContactsStore.forClient(client).loaded;

  // A chat listed in Junk never notifies; its unread count still shows on
  // the Junk row of the chat list.
  if (await _listedInJunk(client, event)) {
    Logs().i('Push helper: the chat is in Junk, no alert.');
    return;
  }

  if (notification.roomId != null &&
      isChatActive(activeRoomId, client, notification.roomId!) &&
      WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed) {
    Logs().v('Room is in foreground. Stop push helper here.');
    return;
  }

  // A bridge filling a new room sends its history as ordinary events. Those
  // never alert, and a rush of them leaves one silent notification.
  final backfill = backfillDetector.classify(
    roomId: event.room.id,
    eventTime: event.originServerTs,
    roomCreated: roomCreationTime(event.room),
    fromBridge: isBridgeGhostEvent(
      event,
      MatrixFeatures.forClient(client).bridgeOf(event.room),
    ),
  );
  if (backfill == null) {
    backfillDetector.noteNews(event.room.id);
  } else {
    Logs().i('Push helper: backfill (${backfill.name}), no alert.');
    if (!backfillDetector.firstBackfill(event.room.id)) return;
  }

  // A message that could not be decrypted shows as one that could not be
  // fetched: under its room and sender, reading "New message".
  final undecryptable = event.type == EventTypes.Encrypted;
  final body = undecryptable
      ? l10n.notificationNewMessage
      : notificationBodyOf(event, l10n);

  final shownId = await _showMessageNotification(
    client: client,
    event: event,
    notification: notification,
    body: body,
    l10n: l10n,
    flutterLocalNotificationsPlugin: flutterLocalNotificationsPlugin,
    backfill: backfill,
    mayShow: () {
      if (progress.abandoned) return false;
      progress.shown = true;
      return true;
    },
  );
  if (shownId == null) {
    Logs().i(
      'Push helper: the push finished late; its notification went out '
      'without the message, which a retry brings',
    );
    return;
  }
  if (undecryptable) {
    final retried = clients != null;
    Logs().w(
      pushFallbackLog(
        step: PushStep.decrypt,
        // A failed decryption leaves its reason as the event's text,
        // which, like any message text, stays out of the log.
        error: event.content['msgtype'] == MessageTypes.BadEncrypted
            ? MessageTypes.BadEncrypted
            : 'not decrypted',
        cause: PushFailureCause.undecryptable,
        shown: 'in the conversation${retried ? _retriedLog : ''}',
      ),
    );
    if (retried) {
      await pushRetries.add(
        client,
        PushRetry(
          clientName: client.clientName,
          notification: notification,
          notificationId: shownId,
          line: (time: event.originServerTs, text: body),
          cause: PushFailureCause.undecryptable,
        ),
        flutterLocalNotificationsPlugin,
      );
    }
  }
  Logs().v('Push helper has been completed!');
}

/// How the log line of a notification shown without its message says that
/// it is retried.
const _retriedLog = '; retrying once after the next sync';

/// Shows [event] with the text [body] in the notification of its
/// conversation: on Android one notification per conversation, its
/// messaging style holding the messages shown so far; on Apple platforms
/// one per message. Returns the notification's id.
///
/// An event without a sender stands for a message whose sender is not
/// known: its line goes under the conversation's name and picture.
/// [senderName] names the sender where the room's members do not.
///
/// With [localOnly] nothing is asked of the homeserver: pictures come from
/// the cache or are drawn, photos are left out, and the conversation's
/// shortcut stays as its earlier notifications and the share targets
/// published it.
///
/// With [replacing], the message takes the place of that stand-in, without
/// alerting again; nothing is shown when the stand-in's line is gone,
/// dismissed or opened. [mayShow] is asked last, right before showing; when
/// it says no, nothing is shown and this returns null.
Future<int?> _showMessageNotification({
  required Client client,
  required Event event,
  required PushNotification notification,
  required String body,
  required L10n l10n,
  required FlutterLocalNotificationsPlugin flutterLocalNotificationsPlugin,
  String? senderName,
  BackfillReason? backfill,
  bool localOnly = false,
  PushRetry? replacing,
  bool Function()? mayShow,
}) async {
  final room = event.room;
  final senderKnown = event.senderId.isNotEmpty;

  // A room in a merged contact shares one conversation (notification,
  // channel, shortcut) with the contact's other rooms.
  final conversation = notificationConversation(client, room.id);
  final id = '${client.clientName}_$conversation'.hashCode;

  final roomName =
      notificationConversationName(client, room.id, MatrixLocals(l10n)) ??
      room.chatDisplayname(MatrixLocals(l10n));

  // The person object for the android message style notification

  final ownUser = room.unsafeGetUserFromMemoryOrFallback(client.userID!);

  Future<Uint8List?> picture(Uri? uri) => localOnly
      ? client.cachedNotificationAvatar(uri)
      : client.tryDownloadNotificationAvatar(uri);
  final userAvatarFile = await picture(ownUser.avatarUrl);
  // In a one-to-one chat the sender is the person, with the picture the
  // app shows for them: their address book photo, else their network's.
  final senderAvatarFile = room.isOneToOne || !senderKnown
      ? await personPictureBytes(room, picture)
      : await picture(event.senderFromMemoryOrFallback.avatarUrl);

  final shownSenderName =
      senderName ??
      (senderKnown
          ? event.senderFromMemoryOrFallback.calcDisplayname()
          : roomName);
  // A sender without a picture gets their initials, as in the app.
  final senderIcon =
      senderAvatarFile ?? await renderFallbackAvatar(shownSenderName);
  // Show notification

  // Photos and videos show in the notification. Anything that goes wrong
  // getting one leaves the text, never no notification.
  final media = PlatformInfos.isAndroid && !localOnly
      ? await notificationMediaOf(event)
      : null;

  final newMessage = notificationMessage(
    event,
    body: body,
    person: Person(
      bot: notificationSenderIsBot(event),
      key: senderKnown ? event.senderId : null,
      name: shownSenderName,
      icon: senderIcon == null ? null : ByteArrayAndroidIcon(senderIcon),
    ),
    media: media,
  );

  final messagingStyleInformation = await _withPictures(
    await shownMessagingStyle(id),
    room: room,
    ownUserId: client.userID,
    ownPicture: userAvatarFile,
    sender: event.senderId,
    senderPicture: senderIcon,
    picture: picture,
  );
  final activeMessages = messagingStyleInformation?.messages;
  final standIn = replacing?.line == null
      ? null
      : activeMessages?.indexWhere(replacing!.standsIn);
  if (standIn != null && standIn >= 0) {
    activeMessages![standIn] = newMessage;
  } else if (replacing?.line != null) {
    return null;
  } else if (activeMessages != null) {
    // The edit that brings a bridge's awaited attachment takes the line of
    // the placeholder notice it edits.
    final merged = withNotificationMessage(
      activeMessages,
      newMessage,
      replacedTime: hasNotificationMedia(event)
          ? await editedEventTime(event)
          : null,
    );
    activeMessages
      ..clear()
      ..addAll(merged);
  }

  final notificationGroupId = room.isOneToOne ? 'directChats' : 'groupChats';
  final groupName = room.isOneToOne ? l10n.directChats : l10n.groups;

  final messageRooms = AndroidNotificationChannelGroup(
    notificationGroupId,
    groupName,
  );

  final android = flutterLocalNotificationsPlugin
      .resolvePlatformSpecificImplementation<
        AndroidFlutterLocalNotificationsPlugin
      >();
  await android?.createNotificationChannelGroup(messageRooms);

  if (PlatformInfos.isAndroid) {
    // A conversation's channel is made under the app's message channel,
    // which Android requires to exist first: on a fresh install, after the
    // app's data was cleared or the user deleted the channel, nothing has
    // made it yet. Made again, it only takes its name.
    await android?.createNotificationChannel(
      AndroidNotificationChannel(
        AppConfig.pushNotificationsChannelId,
        l10n.incomingMessages,
        importance: Importance.high,
      ),
    );
    await AndroidConversationNotifications.createConversationChannel(
      id: AndroidConversationNotifications.channelIdOf(conversation),
      name: roomName,
      groupId: notificationGroupId,
      parentChannelId: AppConfig.pushNotificationsChannelId,
      shortcutId: conversation,
      legacyId: AndroidConversationNotifications.legacyChannelId(conversation),
      sound: AndroidConversationNotifications.newMessageSound,
    );
  }

  final androidPlatformChannelSpecifics = AndroidNotificationDetails(
    AndroidConversationNotifications.channelIdOf(conversation),
    roomName,
    // Before Android 8 there are no channels; the sound is the notification's.
    sound: const RawResourceAndroidNotificationSound(
      AndroidConversationNotifications.newMessageSound,
    ),
    number: notification.counts?.unread,
    category: AndroidNotificationCategory.message,
    shortcutId: conversation,
    // The system only bubbles chats the user allows bubbles for.
    bubbleActivity: AndroidBubble.activityClass,
    styleInformation:
        messagingStyleInformation ??
        MessagingStyleInformation(
          Person(
            name: ownUser.calcDisplayname(),
            icon: userAvatarFile == null
                ? null
                : ByteArrayAndroidIcon(userAvatarFile),
            key: client.userID,
          ),
          conversationTitle: room.isOneToOne ? null : roomName,
          groupConversation: !room.isOneToOne,
          messages: [newMessage],
        ),
    ticker: room.isOneToOne ? body : l10n.senderMessage(shownSenderName, body),
    importance: Importance.high,
    priority: Priority.max,
    // Backfill posts without sound, vibration or heads-up, and a repost of
    // the conversation never alerts again; nor does a message taking the
    // place of its stand-in, which alerted already.
    silent: backfill != null,
    onlyAlertOnce: backfill != null || replacing != null,
    groupKey: client.clientName,
    actions: androidNotificationActions(event, l10n),
  );
  final iOSAttachmentPath = PlatformInfos.isIOS && !localOnly
      ? await client.getIosNotificationPicture(room)
      : null;
  final darwinDetails = DarwinNotificationDetails(
    threadIdentifier: '${notification.clientName}_$conversation',
    categoryIdentifier: darwinMessageCategoryOf(event),
    attachments: iOSAttachmentPath == null
        ? null
        : [
            DarwinNotificationAttachment(
              iOSAttachmentPath,
              identifier: 'image',
            ),
          ],
  );
  // iOS and macOS read separate fields; the attachment is only ever set on
  // iOS.
  final platformChannelSpecifics = NotificationDetails(
    android: androidPlatformChannelSpecifics,
    iOS: darwinDetails,
    macOS: darwinDetails,
  );

  final title = roomName;

  if (PlatformInfos.isAndroid && !localOnly) {
    await AndroidConversationNotifications.publishShortcut(
      id: conversation,
      name: roomName,
      roomUrl: AppConfig.inviteLinkPrefix + room.id,
      // The shortcut's picture is the conversation icon of this
      // notification, so it is pushed with the chat list's picture before
      // the notification is shown.
      avatar: await conversationShortcutIcon(client, room, roomName),
      isImportant: room.isFavourite,
    );
  }

  final needsTitleAndBody = !PlatformInfos.isAndroid;

  // Apple platforms show one notification per message; elsewhere one per
  // conversation, updated as messages come in.
  final shownId = PlatformInfos.isCupertinoStyle
      ? notification.notificationId
      : id;
  if (mayShow?.call() == false) return null;
  await flutterLocalNotificationsPlugin.show(
    id: shownId,
    title: needsTitleAndBody ? title : null,
    body: needsTitleAndBody ? body : null,
    notificationDetails: platformChannelSpecifics,
    payload: FluffyChatPushPayload(
      client.clientName,
      room.id,
      event.eventId,
      // Android's Copy code button carries the code itself.
      code: PlatformInfos.isIOS ? oneTimeCodeOf(event) : null,
    ).toString(),
  );

  // The generic text stood in under the room's id; the message may belong
  // to a merged contact's conversation.
  final standInId = replacing?.notificationId;
  if (standInId != null && standInId != shownId) {
    await flutterLocalNotificationsPlugin.cancel(id: standInId);
  }

  // Send summary notification on Android
  if (PlatformInfos.isAndroid) {
    await updateSummaryNotification(
      clientName: client.clientName,
      l10n: l10n,
      flutterLocalNotificationsPlugin: flutterLocalNotificationsPlugin,
    );
  }
  return shownId;
}

/// Shows [notification] without its message, which [error] kept from
/// loading at [step], from what this device already knows, as the
/// homeserver is likely what failed: in the notification of the message's
/// conversation when the room is known here, under its name and picture and
/// the sender if the push or the database names them, the message reading
/// "New message"; with the generic text when the room is not known, or the
/// conversation's notification cannot be shown. Logs why. With [retry],
/// and an error another try may get past, the stand-in waits in
/// [pushRetries] to take the message after the next sync that works.
Future<void> _showWithoutMessage(
  PushNotification notification, {
  required Object error,
  required PushStep step,
  required Client? client,
  required bool retry,
  required L10n l10n,
  required FlutterLocalNotificationsPlugin flutterLocalNotificationsPlugin,
}) async {
  ({int id, DateTime time, String text})? line;
  if (client != null) {
    try {
      line = await _showInConversation(
        notification,
        client: client,
        l10n: l10n,
        flutterLocalNotificationsPlugin: flutterLocalNotificationsPlugin,
      );
    } catch (e, s) {
      Logs().w('Push helper: unable to show the conversation', e, s);
    }
  }
  final cause = PushFailureCause.of(error);
  final retried = retry && client != null && cause.retried;
  Logs().w(
    pushFallbackLog(
      step: step,
      error: pushErrorName(error),
      cause: cause,
      shown:
          '${line == null ? 'with the generic text' : 'in the conversation'}'
          '${retried ? _retriedLog : ''}',
    ),
  );
  if (line == null) {
    await flutterLocalNotificationsPlugin.show(
      id: notification.notificationId,
      title: l10n.newMessageInFluffyChat,
      body: l10n.openAppToReadMessages,
      notificationDetails: NotificationDetails(
        iOS: DarwinNotificationDetails(
          threadIdentifier: '${notification.clientName}_${notification.roomId}',
        ),
        macOS: DarwinNotificationDetails(
          threadIdentifier: '${notification.clientName}_${notification.roomId}',
        ),
        android: AndroidNotificationDetails(
          AppConfig.pushNotificationsChannelId,
          l10n.incomingMessages,
          number: notification.counts?.unread,
          ticker: l10n.unreadChatsInApp(
            AppSettings.applicationName.value,
            (notification.counts?.unread ?? 0).toString(),
          ),
          importance: Importance.high,
          priority: Priority.max,
          shortcutId: notification.roomId,
          category: AndroidNotificationCategory.message,
          groupKey: notification.clientName,
        ),
      ),
    );
  }
  if (!retried) return;
  await pushRetries.add(
    client,
    PushRetry(
      clientName: client.clientName,
      notification: notification,
      notificationId: line?.id ?? notification.notificationId,
      line: line == null ? null : (time: line.time, text: line.text),
      cause: cause,
    ),
    flutterLocalNotificationsPlugin,
  );
}

/// Shows "New message" in the notification of [notification]'s
/// conversation, from local state alone. Returns the notification's id and
/// the line shown, or null, showing nothing, when the room is not known
/// here.
Future<({int id, DateTime time, String text})?> _showInConversation(
  PushNotification notification, {
  required Client client,
  required L10n l10n,
  required FlutterLocalNotificationsPlugin flutterLocalNotificationsPlugin,
}) async {
  final roomId = notification.roomId!;
  final room =
      client.getRoomById(roomId) ??
      await client.database.getSingleRoom(client, roomId);
  if (room == null) return null;
  // The merged contacts decide the conversation; they load from the
  // database.
  await MergedContactsStore.forClient(
    client,
  ).loaded.timeout(const Duration(seconds: 3), onTimeout: () {});

  final eventId = notification.eventId;
  final senderId =
      notification.sender ??
      (eventId == null
              ? null
              : await client.database.getEventById(eventId, room))
          ?.senderId;
  final text = l10n.notificationNewMessage;
  final time = DateTime.now();
  final id = await _showMessageNotification(
    client: client,
    event: Event(
      content: {'msgtype': MessageTypes.Text, 'body': text},
      type: EventTypes.Message,
      eventId: eventId ?? '',
      senderId: senderId ?? '',
      originServerTs: time,
      room: room,
    ),
    notification: notification,
    body: text,
    l10n: l10n,
    flutterLocalNotificationsPlugin: flutterLocalNotificationsPlugin,
    senderName: notification.senderDisplayName,
    localOnly: true,
  );
  return id == null ? null : (id: id, time: time, text: text);
}

/// Retries [retry] once: fetches its message again and shows it in place
/// of the stand-in, unless the stand-in is gone: dismissed, opened, or
/// cleared as read elsewhere.
Future<void> _retryPush(
  Client client,
  PushRetry retry,
  FlutterLocalNotificationsPlugin flutterLocalNotificationsPlugin,
) => _pushLock.synchronized(() async {
  final progress = _PushProgress()..client = client;
  try {
    if (!await _standInShows(retry, flutterLocalNotificationsPlugin)) {
      Logs().i('Push retry: the notification without its message is gone');
      return;
    }
    final l10n = await L10n.delegate.load(PlatformDispatcher.instance.locale);
    final event = await _fetchPushEvent(
      client,
      retry.notification,
      progress,
    ).timeout(pushTimeout);
    if (event == null) {
      Logs().i('Push retry: the message has been read');
      return;
    }
    if (event.type == EventTypes.Encrypted) {
      Logs().w('Push retry: decrypt failed again; the message stays out');
      return;
    }
    progress.step = PushStep.show;
    await MergedContactsStore.forClient(client).loaded;
    final shown = await _showMessageNotification(
      client: client,
      event: event,
      notification: retry.notification,
      body: notificationBodyOf(event, l10n),
      l10n: l10n,
      flutterLocalNotificationsPlugin: flutterLocalNotificationsPlugin,
      replacing: retry,
    );
    Logs().i(
      shown == null
          ? 'Push retry: the notification without its message is gone'
          : 'Push retry: the message took the place of its stand-in',
    );
  } catch (e) {
    final cause = PushFailureCause.of(e);
    Logs().w(
      'Push retry: ${progress.step.label} '
      '${cause == PushFailureCause.timeout ? 'timed out' : 'failed'}: '
      '${pushErrorName(e)}, ${cause.name}; the message stays out',
    );
  }
});

/// Whether the stand-in of [retry] still shows.
Future<bool> _standInShows(
  PushRetry retry,
  FlutterLocalNotificationsPlugin flutterLocalNotificationsPlugin,
) async {
  if (retry.line == null) {
    final shown = await flutterLocalNotificationsPlugin
        .getActiveNotifications();
    return shown.any((n) => n.id == retry.notificationId);
  }
  final style = await shownMessagingStyle(retry.notificationId);
  return style?.messages?.any(retry.standsIn) ?? false;
}

/// Retries the notifications of [client] that wait in [pushRetries] once a
/// sync works. In the app running in the background there is no sync loop
/// to wait for, so a push syncs once itself, if the account is among those
/// that [waited] before the push: one the push itself left waiting, as a
/// message it could not decrypt even after the SDK's own sync, waits for a
/// later sync. The push then waits for the retries, before the system may
/// freeze the app again.
Future<void> _retryWaiting(Client? client, Set<String> waited) async {
  if (client == null) return;
  try {
    if (waited.contains(client.clientName) &&
        pushRetries.isWaiting(client.clientName) &&
        !client.syncPending) {
      final before = client.onSync.value;
      await client
          .oneShotSync()
          .timeout(const Duration(seconds: 8))
          .catchError((_) {});
      if (!identical(client.onSync.value, before)) {
        await pushRetries.run(client);
      }
    }
    await pushRetries.running(client.clientName);
  } catch (e, s) {
    Logs().w('Push helper: unable to retry the waiting notifications', e, s);
  }
}

/// Loads the event of [notification]. When the homeserver turns down the
/// access token (401 M_UNKNOWN_TOKEN), refreshes it (see
/// [refreshRejectedToken]) and asks once more.
Future<Event?> _fetchPushEvent(
  Client client,
  PushNotification notification,
  _PushProgress progress,
) async {
  progress.step = PushStep.fetchEvent;
  final token = client.accessToken;
  try {
    return await client.getEventByPushNotification(
      notification,
      storeInDatabase: false,
    );
  } on MatrixException catch (e) {
    if (e.error != MatrixError.M_UNKNOWN_TOKEN) rethrow;
    Logs().w('Push helper: 401 M_UNKNOWN_TOKEN, refreshing the token');
    progress.step = PushStep.tokenRefresh;
    if (!await refreshRejectedToken(client, token)) rethrow;
    progress.step = PushStep.fetchEvent;
    return await client.getEventByPushNotification(
      notification,
      storeInDatabase: false,
    );
  }
}

/// The category of a message notification on iOS and macOS: it names the
/// buttons the notification carries, see [darwinNotificationCategories]. The
/// iOS notification service extension sets the same identifier on a push it
/// fills in (ios/Notification Service Extension/NotificationService.swift).
const darwinMessageCategory = 'seam.message';

/// The category of an iOS or macOS notification for a message that holds a
/// one-time code (see [oneTimeCodeOf]), set the same way as
/// [darwinMessageCategory].
const darwinCodeCategory = 'seam.code';

/// Whether the chat of [event], its newest message, is listed in Junk (see
/// [ChatCategorizer]), once the messages sent in it are counted. The iOS
/// notification service extension decides the same for the pushes it shows
/// (`listedInJunk` in ios/Notification Service Extension/
/// NotificationService.swift).
Future<bool> _listedInJunk(Client client, Event event) async {
  final categorizer = ChatCategorizer.forClient(client);
  await categorizer.sentCounts.ready(event.room);
  final category = categorizer.categoryOf(
    event.room,
    savedContact: MergedContact.ofRoom(client, event.room.id) != null,
    latest: event,
  );
  return category == ChatCategory.junk;
}

/// The category of an iOS or macOS notification for the message [event].
String darwinMessageCategoryOf(Event event) =>
    oneTimeCodeOf(event) == null ? darwinMessageCategory : darwinCodeCategory;

/// The buttons of iOS and macOS message notifications, registered with the
/// system once. Their identifiers are the names of
/// [FluffyChatNotificationActions], which is how `notificationTap` finds what
/// to do. A category's buttons are fixed when it is registered, so a message
/// with a one-time code gets a category of its own, whose Copy code button
/// takes the code from the notification's payload
/// ([FluffyChatPushPayload.code]). Its buttons match Android's (see
/// [androidNotificationActions]); none opens the app.
List<DarwinNotificationCategory> darwinNotificationCategories(L10n l10n) {
  final reply = DarwinNotificationAction.text(
    FluffyChatNotificationActions.reply.name,
    l10n.reply,
    buttonTitle: l10n.send,
    placeholder: l10n.writeAMessage,
  );
  final markAsRead = DarwinNotificationAction.plain(
    FluffyChatNotificationActions.markAsRead.name,
    l10n.markAsRead,
  );
  return [
    DarwinNotificationCategory(
      darwinMessageCategory,
      actions: [
        reply,
        markAsRead,
        DarwinNotificationAction.plain(
          FluffyChatNotificationActions.mute.name,
          l10n.mute,
        ),
      ],
    ),
    DarwinNotificationCategory(
      darwinCodeCategory,
      actions: [
        DarwinNotificationAction.plain(
          FluffyChatNotificationActions.copyCode.name,
          l10n.copyCode,
        ),
        reply,
        markAsRead,
      ],
    ),
  ];
}

/// The buttons of an Android notification for [event]. Android shows three
/// at most. A message with a one-time code (see [oneTimeCodeOf]) offers to
/// copy it first, which also marks it read, in place of muting: a code's
/// sender is seldom one to mute from the notification, while replying and
/// marking read without copying stay useful.
List<AndroidNotificationAction>? androidNotificationActions(
  Event event,
  L10n l10n,
) {
  switch (event.type) {
    case EventTypes.Message || EventTypes.Encrypted || EventTypes.Sticker:
      final code = oneTimeCodeOf(event);
      return [
        if (code != null)
          AndroidNotificationAction(
            FluffyChatNotificationActions.copyCode.name,
            l10n.copyOneTimeCode(code),
            clipboardText: code,
          ),
        AndroidNotificationAction(
          FluffyChatNotificationActions.reply.name,
          l10n.reply,
          inputs: [AndroidNotificationActionInput(label: l10n.writeAMessage)],
          allowGeneratedReplies: true,
          semanticAction: SemanticAction.reply,
        ),
        AndroidNotificationAction(
          FluffyChatNotificationActions.markAsRead.name,
          l10n.markAsRead,
          semanticAction: SemanticAction.markAsRead,
        ),
        if (code == null)
          AndroidNotificationAction(
            FluffyChatNotificationActions.mute.name,
            l10n.mute,
            semanticAction: SemanticAction.mute,
          ),
      ];
    default:
      return null;
  }
}

void updateAppBadge(int unreadCount) {
  if (PlatformInfos.isAndroid || PlatformInfos.isMacOS || PlatformInfos.isIOS) {
    if (unreadCount == 0) {
      FlutterNewBadger.removeBadge();
    } else {
      FlutterNewBadger.setBadge(unreadCount);
    }
    return;
  }
}

Future<void> updateSummaryNotification({
  required FlutterLocalNotificationsPlugin flutterLocalNotificationsPlugin,
  required String clientName,
  required L10n l10n,
}) async {
  final activeNotifications =
      (await flutterLocalNotificationsPlugin.getActiveNotifications())
          .where((n) => n.groupKey == clientName && n.id != clientName.hashCode)
          .toList();

  if (activeNotifications.isEmpty) {
    await flutterLocalNotificationsPlugin.cancel(id: clientName.hashCode);
    return;
  }

  if (activeNotifications.any(
    (notification) => notification.id == clientName.hashCode,
  )) {
    // Already have a visible summary notification!
    return;
  }

  await flutterLocalNotificationsPlugin.show(
    id: clientName.hashCode,
    notificationDetails: NotificationDetails(
      android: AndroidNotificationDetails(
        AppConfig.pushNotificationsChannelId,
        l10n.incomingMessages,
        groupKey: clientName,
        setAsGroupSummary: true,
        styleInformation: InboxStyleInformation(
          activeNotifications.map((n) => n.body ?? '').toList(),
        ),
        autoCancel: false,
        silent: true,
      ),
    ),
  );
}

/// What the group summary of [clientName] (see [updateSummaryNotification])
/// opens when tapped: the payload of the one conversation it stands for, or
/// null when it stands for several, in which case the chat list opens.
Future<FluffyChatPushPayload?> summarizedConversation({
  required FlutterLocalNotificationsPlugin flutterLocalNotificationsPlugin,
  required String clientName,
}) async {
  final shown = (await flutterLocalNotificationsPlugin.getActiveNotifications())
      .where((n) => n.groupKey == clientName && n.id != clientName.hashCode)
      .toList();
  if (shown.length != 1) return null;
  final payload = FluffyChatPushPayload.fromString(shown.single.payload ?? '');
  return payload.roomId == null ? null : payload;
}

/// What a notification hands back when it is tapped or a button on it is
/// pressed: `<client>|<room>|<event>`, then `|<code>` on an iOS or macOS
/// notification with a Copy code button. The iOS notification service
/// extension writes the same string (NotificationService.swift).
class FluffyChatPushPayload {
  final String? clientName, roomId, eventId;

  /// The one-time code the Copy code button of an iOS or macOS notification
  /// copies (see [darwinCodeCategory]); null elsewhere, where the button
  /// carries the code itself.
  final String? code;

  FluffyChatPushPayload(
    this.clientName,
    this.roomId,
    this.eventId, {
    this.code,
  });

  factory FluffyChatPushPayload.fromString(String payload) {
    final parts = payload.split('|');
    if (parts.length != 3 && parts.length != 4) {
      return FluffyChatPushPayload(null, null, null);
    }
    return FluffyChatPushPayload(
      parts.first,
      parts[1],
      parts[2],
      code: parts.length == 4 ? parts[3] : null,
    );
  }

  @override
  String toString() =>
      '$clientName|$roomId|$eventId${code == null ? '' : '|$code'}';
}

extension on PushNotification {
  String? get clientName =>
      devices?.firstOrNull?.data?.tryGet<String>('client_name');
  int get notificationId {
    final roomId = this.roomId;
    if (roomId == null) return 0;
    final clientName = this.clientName;
    if (PlatformInfos.isCupertinoStyle) {
      return '${clientName}_${roomId}_$eventId'.hashCode;
    }
    if (clientName == null) return roomId.hashCode;
    return '${clientName}_$roomId'.hashCode;
  }
}

Future<void> cancelNotificationsOnSync(
  SyncUpdate syncUpdate,
  String clientName,
  String userId,
  L10n l10n,
  FlutterLocalNotificationsPlugin flutterLocalNotificationsPlugin, {

  /// The account, to keep a merged contact's notification until all of its
  /// rooms are read.
  Client? client,
}) async {
  final newReadRoomIds =
      syncUpdate.rooms?.join?.entries
          .where(
            (entry) =>
                (entry.value.ephemeral?.any(
                      (event) =>
                          event.type == 'm.receipt' &&
                          event.content.values.any(
                            (value) =>
                                value is Map<String, Object?> &&
                                (value
                                            .tryGetMap<String, Object?>(
                                              'm.read',
                                            )
                                            ?.keys
                                            .contains(userId) ==
                                        true ||
                                    value
                                            .tryGetMap<String, Object?>(
                                              'm.read.private',
                                            )
                                            ?.keys
                                            .contains(userId) ==
                                        true),
                          ),
                    ) ??
                    false) &&
                entry.value.unreadNotifications?.notificationCount == 0,
          )
          .map((entry) => entry.key)
          .toSet() ??
      {};
  if (newReadRoomIds.isEmpty) return;

  List<ActiveNotification>? activeNotifications;

  for (final roomId in newReadRoomIds) {
    if (PlatformInfos.isMacOS || PlatformInfos.isIOS || PlatformInfos.isWeb) {
      activeNotifications ??= await flutterLocalNotificationsPlugin
          .getActiveNotifications();
      for (final notification in activeNotifications) {
        final payload = FluffyChatPushPayload.fromString(
          notification.payload ?? '',
        );
        if (payload.clientName != clientName || payload.roomId != roomId) {
          continue;
        }
        final id = notification.id;
        // TODO: notifications from NSE have no id. How to clean them up?
        if (id == null) continue;
        await flutterLocalNotificationsPlugin.cancel(id: id);
      }
      continue;
    }
    // A merged contact's notification stays until all its rooms are read.
    if (client != null && !notificationConversationRead(client, roomId)) {
      continue;
    }
    final conversation = client == null
        ? roomId
        : notificationConversation(client, roomId);
    // Cancelling the notification of the conversation in an open bubble
    // would close the bubble.
    if (keepsNotificationForBubble(conversation, AndroidBubble.conversation)) {
      continue;
    }
    final id = '${clientName}_$conversation'.hashCode;
    await flutterLocalNotificationsPlugin.cancel(id: id);
  }

  if (PlatformInfos.isAndroid) {
    await updateSummaryNotification(
      clientName: clientName,
      flutterLocalNotificationsPlugin: flutterLocalNotificationsPlugin,
      l10n: l10n,
    );
  }
}
