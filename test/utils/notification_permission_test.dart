// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

// ignore_for_file: depend_on_referenced_packages

import 'package:fluffychat/config/setting_keys.dart';
import 'package:fluffychat/utils/background_push.dart';
import 'package:fluffychat/utils/client_manager.dart';
import 'package:fluffychat/utils/notification_permission.dart';
import 'package:fluffychat/utils/platform_infos.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:matrix/matrix.dart';
import 'package:matrix/src/utils/cached_stream_controller.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _NoContext extends Fake implements BuildContext {}

/// An account on this device, signed in or not. Push setup reads no more
/// of it than this.
class _Account extends Fake implements Client {
  _Account({required this.signedIn}) {
    onLoginStateChanged.add(
      signedIn ? LoginState.loggedIn : LoginState.loggedOut,
    );
  }

  final bool signedIn;

  @override
  String get clientName => signedIn ? 'signed in' : 'signed out';

  @override
  final onLoginStateChanged = CachedStreamController<LoginState>();

  @override
  bool isLogged() => signedIn;
}

/// iOS and macOS ask for permission to show notifications when the
/// notifications plugin is initialized with its request flags on, or when
/// it is asked with requestPermissions. Seam initializes the plugin at
/// start, before anyone signed in, so the system prompt waits for the first
/// account, as on Android.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('dexterous.com/flutter/local_notifications');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  /// The calls the plugin made to its native side, in order.
  final calls = <MethodCall>[];

  /// The accounts [BackgroundPush] sees. It keeps the list it was made
  /// with, so tests change what is in it.
  final clients = <Client>[];
  late BackgroundPush push;

  /// The calls made while [push] started, before any test ran.
  late List<MethodCall> startCalls;

  void runAs(String os) {
    PlatformInfos.debugOperatingSystem = os;
    debugDefaultTargetPlatformOverride = os == 'ios'
        ? TargetPlatform.iOS
        : TargetPlatform.macOS;
    FlutterLocalNotificationsPlatform.instance = os == 'ios'
        ? IOSFlutterLocalNotificationsPlugin()
        : MacOSFlutterLocalNotificationsPlugin();
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call);
      return switch (call.method) {
        'initialize' || 'requestPermissions' => true,
        _ => null,
      };
    });
  }

  /// Whether [call] makes the system ask the user, if it has not yet.
  bool asks(MethodCall call) {
    final arguments = call.arguments as Map?;
    return switch (call.method) {
      'initialize' =>
        arguments?['requestAlertPermission'] == true ||
            arguments?['requestBadgePermission'] == true ||
            arguments?['requestSoundPermission'] == true,
      'requestPermissions' =>
        arguments?['alert'] == true &&
            arguments?['badge'] == true &&
            arguments?['sound'] == true,
      _ => false,
    };
  }

  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    await AppSettings.init(loadWebConfigFile: false);
    runAs('ios');
    push = BackgroundPush.clientOnly(clients);
    for (var i = 0; i < 200; i++) {
      if (calls.any((c) => c.method == 'initialize')) break;
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
    startCalls = List.of(calls);
  });

  setUp(() {
    calls.clear();
    clients.clear();
  });

  tearDown(() {
    messenger.setMockMethodCallHandler(channel, null);
    PlatformInfos.debugOperatingSystem = null;
    debugDefaultTargetPlatformOverride = null;
  });

  group('iOS', () {
    test('the plugin is initialized at start', () {
      expect(startCalls.map((c) => c.method), contains('initialize'));
    });

    test('nothing asks while no account is signed in', () async {
      clients.add(_Account(signedIn: false));
      runAs('ios');
      await push.setupPush(_NoContext());
      expect(startCalls.where(asks), isEmpty);
      expect(calls.where(asks), isEmpty);
    });

    test('the first account to sign in is asked when push is set up', () async {
      clients.add(_Account(signedIn: false));
      runAs('ios');
      await push.setupPush(_NoContext());
      expect(calls.where(asks), isEmpty);

      clients
        ..clear()
        ..add(_Account(signedIn: true));
      await push.setupPush(_NoContext());
      expect(calls.where(asks), hasLength(1));
    });

    test('an account signed in at start is asked at start', () async {
      clients.add(_Account(signedIn: true));
      runAs('ios');
      await push.setupPush(_NoContext());
      expect([...startCalls, ...calls].where(asks), isNotEmpty);
    });
  });

  group('macOS', () {
    // Matrix asks for each account after its first sync, which comes only
    // once it is signed in.
    test('nothing asks while no account is signed in', () async {
      runAs('macos');
      await requestAppleNotificationPermission([_Account(signedIn: false)]);
      expect(calls.where(asks), isEmpty);
    });

    test('a signed-in account is asked', () async {
      runAs('macos');
      await requestAppleNotificationPermission([_Account(signedIn: true)]);
      expect(calls.where(asks), hasLength(1));
    });
  });

  for (final os in ['ios', 'macos']) {
    test('$os: an init notification does not ask', () async {
      runAs(os);
      await ClientManager.sendInitNotification('Title', 'Body');
      expect(calls.map((c) => c.method), contains('initialize'));
      expect(calls.where(asks), isEmpty);
    });
  }
}
