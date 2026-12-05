// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:fluffychat/utils/android_share_targets.dart';
import 'package:fluffychat/utils/merged_contacts/conversation.dart';
import 'package:fluffychat/utils/merged_contacts/store.dart';
import 'package:fluffychat/utils/platform_infos.dart';
import 'package:flutter/services.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:matrix/matrix.dart';

/// The route a chat bubble opens for the conversation [conversationId] its
/// notification names: a room ID, or `contact_<id>` for a merged contact
/// (see [notificationConversation]). Null when the contact is gone.
///
/// A room that is not known yet (the bubble can start the app before the
/// first sync) still gets its own route; only a contact needs the store.
String? bubbleRoute(
  String conversationId, {
  required bool Function(String roomId) hasRoom,
  required bool Function(String contactId) hasContact,
  required String? Function(String roomId) contactIdOf,
}) =>
    shareTargetRoute(
      conversationId,
      hasRoom: hasRoom,
      hasContact: hasContact,
      contactIdOf: contactIdOf,
    ) ??
    (contactIdOfConversation(conversationId) == null
        ? '/rooms/$conversationId'
        : null);

/// Whether a bubble showing [bubbleLocation] may navigate to [location]: the
/// bubble's own chat and the pages below it (details, search, media).
/// Everything else (the chat list, settings, another chat) is outside it.
bool bubbleAllows(String location, String bubbleLocation) {
  final path = Uri.parse(location).path;
  final root = Uri.parse(bubbleLocation).path;
  return path == root || path.startsWith('$root/');
}

/// Whether the notification of [conversation] must stay posted: the system
/// removes a bubble (and kills the app's process with its task) when the
/// notification behind it is cancelled, so the conversation shown in the open
/// bubble, [bubbleConversation], keeps its notification until the bubble is
/// left.
bool keepsNotificationForBubble(
  String conversation,
  String? bubbleConversation,
) => bubbleConversation != null && conversation == bubbleConversation;

/// Android chat bubbles run on the same Flutter engine as the main window
/// (see `BubbleActivity.kt`), so the bubble tells Dart which room to show.
///
/// A bubble shows that one conversation and nothing else: [redirect] keeps
/// the router inside it, and the chat page drops its back button and offers
/// [openInApp] instead.
abstract final class AndroidBubble {
  static const _channel = MethodChannel('chat.fluffy.fluffychat/bubble');

  /// The activity class that notifications name as their bubble.
  static const activityClass = 'chat.fluffy.fluffychat.BubbleActivity';

  /// Whether the app is currently drawn inside a chat bubble.
  static final isActive = ValueNotifier<bool>(false);

  /// The location of the conversation the bubble shows, while [isActive].
  static String? location;

  /// The notification conversation (see [notificationConversation]) and the
  /// notification ID of the open bubble, while [isActive]. Cancelling that
  /// notification would remove the bubble.
  static String? conversation;
  static int? notificationId;

  /// Where the app was before the bubble took the router over, while
  /// [isActive]: the main window goes back there when it comes back to the
  /// front, so a bubble for another chat leaves the window on its own.
  static String? _returnTo;

  static GoRouter? _router;

  static void init(GoRouter router, List<Client> Function() clients) {
    if (!PlatformInfos.isAndroid) return;
    _router = router;
    _channel.setMethodCallHandler((call) async {
      switch (call.method) {
        case 'openRoom':
          _openRoom(router, clients(), call.arguments as String);
        case 'leaveBubble':
          leave();
      }
    });
    // A bubble opened while the app was closed starts the engine itself, and
    // its first openRoom call can arrive before this handler exists.
    _channel
        .invokeMethod<String>('takePendingRoom')
        .then((conversationId) {
          if (conversationId != null) {
            _openRoom(router, clients(), conversationId);
          }
        })
        .catchError((Object e, StackTrace s) {
          Logs().w('Unable to ask for a pending bubble room', e, s);
        });
  }

  /// Keeps the router inside the bubble's conversation: the location to go
  /// to instead of [uri], or null when it is allowed (or no bubble is open).
  static String? redirect(Uri uri) {
    final bubbleLocation = location;
    if (!isActive.value || bubbleLocation == null) return null;
    return bubbleAllows(uri.toString(), bubbleLocation) ? null : bubbleLocation;
  }

  /// The main window came back to the front: the app is no longer in a
  /// bubble, and the window shows again what it showed before the bubble
  /// opened. The conversation's notification, kept while the bubble was
  /// open, goes now: the chat was read there.
  static void leave() {
    final id = notificationId;
    final back = _returnTo;
    isActive.value = false;
    location = null;
    conversation = null;
    notificationId = null;
    _returnTo = null;
    final router = _router;
    if (back != null && router != null && back != _locationOf(router)) {
      router.go(back);
    }
    if (id == null) return;
    FlutterLocalNotificationsPlugin().cancel(id: id).catchError((
      Object e,
      StackTrace s,
    ) {
      Logs().w('Unable to clear the bubble notification', e, s);
    });
  }

  /// Opens the bubble's conversation in the full app and closes the bubble.
  static Future<void> openInApp() async {
    // The window takes the bubble's conversation, not what it showed before.
    _returnTo = null;
    try {
      await _channel.invokeMethod<void>('openInApp');
    } catch (e, s) {
      Logs().w('Unable to open the bubble in the app', e, s);
    }
  }

  static void _openRoom(
    GoRouter router,
    List<Client> clients,
    String conversationId,
  ) {
    final client = clients.firstWhere(
      (c) => c.isLogged(),
      orElse: () => clients.first,
    );
    final store = MergedContactsStore.forClient(client);
    final route = bubbleRoute(
      conversationId,
      hasRoom: (roomId) => client.getRoomById(roomId) != null,
      hasContact: (contactId) => store.contactById(contactId) != null,
      contactIdOf: (roomId) => store.contactForRoom(roomId)?.id,
    );
    if (route == null) {
      Logs().w('Bubble for an unknown conversation $conversationId');
      return;
    }
    // A bubble opened over another keeps the first one's return.
    if (!isActive.value) _returnTo = _locationOf(router);
    location = route;
    conversation = conversationId;
    notificationId = '${client.clientName}_$conversationId'.hashCode;
    isActive.value = true;
    router.go(route);
  }

  static String _locationOf(GoRouter router) =>
      router.routerDelegate.currentConfiguration.uri.toString();
}
