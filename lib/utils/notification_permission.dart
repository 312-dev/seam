// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:matrix/matrix.dart';

import 'platform_infos.dart';

/// Settings for initializing the notifications plugin on iOS and macOS
/// without asking for permission to show notifications.
///
/// The plugin asks on initialize() unless told not to, and Seam initializes
/// it at start, before anyone has signed in.
/// [requestAppleNotificationPermission] asks once an account is signed in.
/// The [notificationCategories] are registered either way: the system takes
/// them without the permission.
DarwinInitializationSettings darwinInitializationSettings({
  List<DarwinNotificationCategory> notificationCategories = const [],
}) => DarwinInitializationSettings(
  requestAlertPermission: false,
  requestBadgePermission: false,
  requestSoundPermission: false,
  notificationCategories: notificationCategories,
);

/// Asks iOS or macOS for permission to show notifications, with alerts,
/// badges and sounds, once one of [clients] is signed in. Android asks at
/// the same point, when push is set up after sign-in.
///
/// The system shows its prompt only the first time; after that it answers
/// with the user's choice at once. Returns whether notifications are
/// allowed, or null when nothing was asked: on another platform, or while
/// no account is signed in.
Future<bool?> requestAppleNotificationPermission(
  Iterable<Client> clients,
) async {
  if (!clients.any((client) => client.isLogged())) return null;
  final plugin = FlutterLocalNotificationsPlugin();
  try {
    if (PlatformInfos.isIOS) {
      return await plugin
          .resolvePlatformSpecificImplementation<
            IOSFlutterLocalNotificationsPlugin
          >()
          ?.requestPermissions(alert: true, badge: true, sound: true);
    }
    if (PlatformInfos.isMacOS) {
      return await plugin
          .resolvePlatformSpecificImplementation<
            MacOSFlutterLocalNotificationsPlugin
          >()
          ?.requestPermissions(alert: true, badge: true, sound: true);
    }
  } catch (e, s) {
    Logs().w('Unable to ask for permission to show notifications', e, s);
  }
  return null;
}
