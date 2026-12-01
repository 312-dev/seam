// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

// ignore_for_file: depend_on_referenced_packages

import 'package:fluffychat/config/setting_keys.dart';
import 'package:fluffychat/utils/client_manager.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// The notification plugin's initialize() replaces its tap handler with the
/// one it is given, none included. An init notification posted after the
/// app set its handler must not leave later taps going nowhere.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('dexterous.com/flutter/local_notifications');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  late InitializationSettings Function() initSettings;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    await AppSettings.init(loadWebConfigFile: false);
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    FlutterLocalNotificationsPlatform.instance =
        AndroidFlutterLocalNotificationsPlugin();
    messenger.setMockMethodCallHandler(
      channel,
      (call) async => call.method == 'initialize' ? true : null,
    );
    // Android's only: the Windows ones would register the toast identity
    // on a Windows test host.
    initSettings = ClientManager.initNotificationSettings;
    ClientManager.initNotificationSettings = () => const InitializationSettings(
      android: AndroidInitializationSettings('notifications_icon'),
    );
  });

  tearDown(() {
    ClientManager.initNotificationSettings = initSettings;
    messenger.setMockMethodCallHandler(channel, null);
    debugDefaultTargetPlatformOverride = null;
  });

  /// The plugin's Android side reporting a tap on a notification.
  Future<void> tapNotification() => messenger.handlePlatformMessage(
    channel.name,
    const StandardMethodCodec().encodeMethodCall(
      const MethodCall('didReceiveNotificationResponse', {
        'notificationId': 7,
        'actionId': null,
        'input': null,
        'payload': r'client|!room:x|$event',
        'notificationResponseType': 0,
      }),
    ),
    (_) {},
  );

  test('taps are still handled after an init notification', () async {
    final taps = <NotificationResponse>[];
    await ClientManager.initializeNotificationTaps(
      settings: const InitializationSettings(
        android: AndroidInitializationSettings('notifications_icon'),
      ),
      onTap: taps.add,
    );
    await tapNotification();
    expect(taps, hasLength(1));

    await ClientManager.sendInitNotification('Title', 'Body');
    await tapNotification();
    expect(taps, hasLength(2));
    expect(taps.last.payload, r'client|!room:x|$event');
  });

  test('an init notification before the handler is set still initializes '
      'the plugin', () async {
    final calls = <String>[];
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call.method);
      return call.method == 'initialize' ? true : null;
    });
    await ClientManager.sendInitNotification('Title', 'Body');
    expect(calls, ['initialize', 'show']);
  });
}
