// SPDX-FileCopyrightText: 2019-Present Christian Kußowski
// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
// Copyright (C) 2020, 2021 Famedly GmbH
// Copyright (C) 2021 Fluffychat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:ui';

//<GOOGLE_SERVICES>import 'package:fcm_shared_isolate/fcm_shared_isolate.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/main.dart';
import 'package:fluffychat/utils/apple_push.dart';
import 'package:fluffychat/utils/client_manager.dart';
import 'package:fluffychat/utils/notification_background_handler.dart';
import 'package:fluffychat/utils/notification_permission.dart';
import 'package:fluffychat/utils/push_helper.dart';
import 'package:fluffychat/utils/unified_push_gateway.dart';
import 'package:fluffychat/widgets/fluffy_chat_app.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:material_ui/material_ui.dart';
import 'package:matrix/matrix.dart';
import 'package:unifiedpush/unifiedpush.dart';
import 'package:unifiedpush_ui/unifiedpush_ui.dart';

import '../config/app_config.dart';
import '../config/setting_keys.dart';
import '../widgets/matrix.dart';
import 'platform_infos.dart';

/// How an Android phone receives pushes while Seam is closed.
enum AndroidPushRoute {
  /// Through the UnifiedPush distributor the user installed.
  unifiedPush,

  /// Through Firebase Cloud Messaging and Seam's push gateway.
  firebase,

  /// Not at all: the build has no FCM (or no gateway) and no distributor is
  /// installed.
  none,
}

/// Which Android push route the user asked for when both are possible.
enum AndroidPushPreference {
  /// Seam's Firebase route. The default.
  firebase,

  /// The UnifiedPush distributor the user installed.
  unifiedPush;

  /// The preference stored under [AppSettings.androidPushPreference], the
  /// default for a value nobody wrote.
  static AndroidPushPreference parse(String stored) => values.firstWhere(
    (p) => p.name == stored,
    orElse: () => AndroidPushPreference.firebase,
  );
}

class BackgroundPush {
  static BackgroundPush? _instance;

  /// The route the user's [preference] picks, or the other route when the
  /// preferred one is unavailable, or none when neither is.
  ///
  /// Firebase is available in a build that links FCM ([firebaseLinked]) and
  /// has a gateway to send through; UnifiedPush when a distributor is
  /// installed ([hasDistributor]). So a Play build with ntfy installed uses
  /// Firebase unless the user chose UnifiedPush, and an F-Droid build with
  /// ntfy installed uses UnifiedPush whatever the preference says.
  static AndroidPushRoute androidPushRoute({
    required bool hasDistributor,
    required bool firebaseLinked,
    required String gatewayUrl,
    AndroidPushPreference preference = AndroidPushPreference.firebase,
  }) {
    final firebaseAvailable = firebaseLinked && gatewayUrl.isNotEmpty;
    final order = preference == AndroidPushPreference.firebase
        ? [AndroidPushRoute.firebase, AndroidPushRoute.unifiedPush]
        : [AndroidPushRoute.unifiedPush, AndroidPushRoute.firebase];
    for (final route in order) {
      final available = route == AndroidPushRoute.firebase
          ? firebaseAvailable
          : hasDistributor;
      if (available) return route;
    }
    return AndroidPushRoute.none;
  }

  /// Whether to tell the user that push is unavailable, unless they asked
  /// not to be told again ([dismissed]). Only a build without FCM tells
  /// them, as installing a distributor is their way to get push. A build
  /// that links FCM stays quiet when FCM gives no token, on a phone without
  /// Google Play services, and only logs it.
  static bool warnsNoPush({
    required bool firebaseLinked,
    required bool dismissed,
  }) => !firebaseLinked && !dismissed;
  final FlutterLocalNotificationsPlugin _flutterLocalNotificationsPlugin =
      FlutterLocalNotificationsPlugin();

  List<Client> _clients;

  List<Client> get clients => matrix?.widget.clients ?? _clients;

  MatrixState? matrix;
  String? _fcmToken;

  String? get fcmToken => _fcmToken;
  void Function(String errorMsg)? onFcmError;
  L10n? l10n;

  Future<void> loadLocale() async {
    final context = matrix?.context;
    // inspired by _lookupL10n in .dart_tool/flutter_gen/gen_l10n/l10n.dart
    l10n ??=
        (context != null && context.mounted ? L10n.of(context) : null) ??
        (await L10n.delegate.load(PlatformDispatcher.instance.locale));
  }

  final pendingTests = <String, Completer<void>>{};
  bool firebaseEnabled = false;

  //<GOOGLE_SERVICES>final firebase = FcmSharedIsolate();

  DateTime? lastReceivedPush;

  bool upAction = false;

  Future<void> _init() async {
    //<GOOGLE_SERVICES>firebaseEnabled = true;
    // Notifications shown without their message before the app last
    // stopped get their message after the next sync, even if no push comes.
    unawaited(pushRetries.watch(clients, _flutterLocalNotificationsPlugin));
    try {
      mainIsolateReceivePort?.listen((message) async {
        try {
          await notificationTap(
            NotificationResponseJson.fromJsonString(message),
            clients: clients,
            router: FluffyChatApp.router,
            l10n: l10n,
          );
        } catch (e, s) {
          Logs().wtf('Main Notification Tap crashed', e, s);
        }
      });
      if (PlatformInfos.isAndroid) {
        final port = ReceivePort();
        IsolateNameServer.removePortNameMapping('background_tab_port');
        IsolateNameServer.registerPortWithName(
          port.sendPort,
          'background_tab_port',
        );
        port.listen((message) async {
          try {
            await notificationTap(
              NotificationResponseJson.fromJsonString(message),
              clients: clients,
              router: FluffyChatApp.router,
              l10n: l10n,
            );
          } catch (e, s) {
            Logs().wtf('Main Notification Tap crashed', e, s);
          }
        });
      }
      await loadLocale();
      await ClientManager.initializeNotificationTaps(
        settings: InitializationSettings(
          android: const AndroidInitializationSettings('notifications_icon'),
          iOS: darwinInitializationSettings(
            notificationCategories: darwinNotificationCategories(l10n!),
          ),
        ),
        onTap: (response) => notificationTap(
          response,
          clients: clients,
          router: FluffyChatApp.router,
          l10n: l10n,
        ),
        onBackgroundTap: notificationTapBackground,
      );
      // At info level so a release log shows when taps got their handler.
      Logs().i('Notification taps are handled from now on');
      //<GOOGLE_SERVICES>firebase.setListeners(
      //<GOOGLE_SERVICES>  onMessage: (message) => pushHelper(
      //<GOOGLE_SERVICES>    PushNotification.fromJson(
      //<GOOGLE_SERVICES>       message.tryGetMap<String, Object>('data') ?? message,
      //<GOOGLE_SERVICES>    ),
      //<GOOGLE_SERVICES>    clients: clients,
      //<GOOGLE_SERVICES>    l10n: l10n,
      //<GOOGLE_SERVICES>    activeRoomId: matrix?.activeRoomId,
      //<GOOGLE_SERVICES>    flutterLocalNotificationsPlugin: _flutterLocalNotificationsPlugin,
      //<GOOGLE_SERVICES>  ),
      //<GOOGLE_SERVICES>);
      if (Platform.isAndroid) {
        await UnifiedPush.initialize(
          onNewEndpoint: _newUpEndpoint,
          onRegistrationFailed: (_, i) => _upUnregistered(i),
          onUnregistered: _upUnregistered,
          onMessage: _onUpMessage,
        );
      }
    } catch (e, s) {
      Logs().e('Unable to initialize Flutter local notifications', e, s);
    }
  }

  BackgroundPush._(this._clients) {
    _init();
  }

  factory BackgroundPush.clientOnly(List<Client> clients) {
    return _instance ??= BackgroundPush._(clients);
  }

  factory BackgroundPush(
    MatrixState matrix, {
    void Function(String errorMsg)? onFcmError,
  }) {
    final instance = BackgroundPush.clientOnly(matrix.widget.clients);
    instance.matrix = matrix;
    // ignore: prefer_initializing_formals
    instance.onFcmError = onFcmError;
    return instance;
  }

  /// Makes sure that there is exactly ONE pusher with these settings for this
  /// client and deletes all other pushers if not.
  Future<void> setupPusher({
    required Client client,
    String? gatewayUrl,
    String? token,
    String? appIdBase,
  }) async {
    if (PlatformInfos.isIOS) {
      //<GOOGLE_SERVICES>await firebase.requestPermission();
    }
    if (PlatformInfos.isAndroid && !isIntegrationTest) {
      _flutterLocalNotificationsPlugin
          .resolvePlatformSpecificImplementation<
            AndroidFlutterLocalNotificationsPlugin
          >()
          ?.requestNotificationsPermission();
    }
    final appDisplayName = PlatformInfos.appDisplayName;

    final pushers =
        await (client.getPushers().catchError((e) {
          Logs().w('[Push] Unable to request pushers', e);
          return <Pusher>[];
        })) ??
        [];

    // we need the deviceAppId to remove potential legacy pusher
    var deviceAppId =
        '${appIdBase ?? AppConfig.pushNotificationsAppId}.${client.deviceID}';
    // appId may only be up to 64 chars as per spec
    if (deviceAppId.length > 64) {
      deviceAppId = deviceAppId.substring(0, 64);
    }
    final thisAppId = deviceAppId;
    if (gatewayUrl == null || token == null) {
      Logs().w('[Push] Missing required push credentials');
      return;
    }

    if (pushers.any(
      (currentPusher) =>
          currentPusher.pushkey == token &&
          currentPusher.data.additionalProperties['client_name'] ==
              client.clientName &&
          currentPusher.kind == 'http' &&
          currentPusher.appId == thisAppId &&
          currentPusher.appDisplayName == appDisplayName &&
          currentPusher.deviceDisplayName == client.deviceName &&
          currentPusher.lang == 'en' &&
          currentPusher.data.url.toString() == gatewayUrl &&
          currentPusher.data.format ==
              AppSettings.pushNotificationsPusherFormat.value &&
          currentPusher.data.additionalProperties['data_message'] ==
              pusherDataMessageFormat,
    )) {
      Logs().i('[Push] Pusher already set for ${client.deviceID}');
      return;
    }

    if (!client.isLogged()) return;

    final legacyPushers = pushers.where(
      (pusher) =>
          pusher.appId == thisAppId || // To migrate older app-id format:
          ((pusher.appId == 'chat.fluffy.fluffychat.data_message' ||
                  pusher.appId == 'chat.fluffy.fluffychat') &&
              pusher.pushkey == token),
    );
    for (final pusher in legacyPushers) {
      try {
        await client.deletePusher(pusher);
        Logs().i('[Push] Removed legacy pusher for ${client.deviceID}');
      } catch (err) {
        Logs().w(
          '[Push] Failed to remove old pusher for ${client.deviceID}',
          err,
        );
      }
    }

    Logs().i('Need to set new pusher for ${client.clientName}');
    try {
      await client.postPusher(
        Pusher(
          pushkey: token,
          appId: thisAppId,
          appDisplayName: appDisplayName,
          deviceDisplayName: PlatformInfos.appDisplayName,
          lang: 'en',
          data: PusherData(
            url: Uri.parse(gatewayUrl),
            format: AppSettings.pushNotificationsPusherFormat.value,
            additionalProperties: {
              'client_name': client.clientName,
              'data_message': pusherDataMessageFormat,
            },
          ),
          kind: 'http',
        ),
        append: true,
      );
    } catch (e, s) {
      Logs().e('[Push] Unable to set pushers', e, s);
    }
  }

  final pusherDataMessageFormat = Platform.isAndroid;

  static bool _wentToRoomOnStartup = false;

  AndroidPushRoute _androidPushRoute({required bool hasDistributor}) =>
      androidPushRoute(
        hasDistributor: hasDistributor,
        firebaseLinked: firebaseEnabled,
        gatewayUrl: AppSettings.pushNotificationsGatewayUrl.value,
        preference: AndroidPushPreference.parse(
          AppSettings.androidPushPreference.value,
        ),
      );

  Future<void> setupPush(BuildContext context) async {
    final hasDistributor =
        PlatformInfos.isAndroid &&
        (await UnifiedPush.getDistributors()).isNotEmpty;
    final route = PlatformInfos.isAndroid
        ? _androidPushRoute(hasDistributor: hasDistributor)
        : null;
    Logs().i(
      '[Push] setupPush route=$route distributor=$hasDistributor '
      'firebaseLinked=$firebaseEnabled '
      'gateway=${AppSettings.pushNotificationsGatewayUrl.value} '
      'preference=${AppSettings.androidPushPreference.value} '
      'upRegistered=${AppSettings.unifiedPushRegistered.value} '
      'upAction=$upAction',
    );
    if (route == AndroidPushRoute.unifiedPush) {
      unawaited(repairUnifiedPushPusher());
    }
    if (route == AndroidPushRoute.unifiedPush && context.mounted) {
      await UnifiedPushUi(
        context: context,
        instances: ['default'],
        unifiedPushFunctions: UPFunctions(),
        showNoDistribDialog: false,
        onNoDistribDialogDismissed: () {}, // TODO: Implement me
      ).registerAppWithDialog();
    } else {
      // This device still holds a UnifiedPush registration although Firebase
      // is the route now (the default, or the user's choice): the move
      // below ends it, whatever the UnifiedPush callbacks did before.
      final leavingUnifiedPush =
          route == AndroidPushRoute.firebase &&
          AppSettings.unifiedPushRegistered.value;
      // iOS asks for permission to show notifications once an account is
      // signed in, as Android does in setupPusher, and waits for the answer
      // before it asks for the APNs token.
      if (PlatformInfos.isIOS) {
        await requestAppleNotificationPermission(clients);
      }
      for (final client in clients) {
        Logs().d('SetupPush for Client ${client.clientName}');
        if (client.onLoginStateChanged.value != LoginState.loggedIn ||
            !PlatformInfos.isMobile ||
            matrix == null) {
          Logs().i(
            '[Push] setupPush stops: login=${client.onLoginStateChanged.value} '
            'matrix=${matrix != null}',
          );
          return;
        }
        // Do not setup unifiedpush if this has been initialized by
        // an unifiedpush action
        if (upAction && !leavingUnifiedPush) {
          Logs().i('[Push] setupPush stops: started by a UnifiedPush action');
          return;
        }
        if (PlatformInfos.isIOS) {
          await setupApplePush(client);
        } else {
          await setupFirebase(client);
        }
      }
      // Only once FCM gave a token, so a phone without Google Play services
      // keeps the UnifiedPush push it has.
      if (leavingUnifiedPush && (_fcmToken?.isNotEmpty ?? false)) {
        await leaveUnifiedPush();
      }
    }
    openRoomFromNotification();
  }

  /// Ends this device's UnifiedPush push: deletes the UnifiedPush pusher
  /// from each client's homeserver, unregisters from the distributor and
  /// forgets the endpoint. Setting up the FCM pusher already replaces a
  /// pusher with this device's app id; this removes it as well when that
  /// did not happen, so that exactly one Seam pusher is left.
  Future<void> leaveUnifiedPush() async {
    final endpoint = AppSettings.unifiedPushEndpoint.value;
    Logs().i('[Push] Moving from UnifiedPush to Firebase');
    if (endpoint.isNotEmpty) {
      for (final client in clients) {
        if (!client.isLogged()) continue;
        try {
          final pushers = await client.getPushers() ?? [];
          for (final pusher in pushers.where((p) => p.pushkey == endpoint)) {
            await client.deletePusher(pusher);
          }
        } catch (e, s) {
          Logs().w('[Push] Unable to delete the UnifiedPush pusher', e, s);
        }
      }
    }
    try {
      await UnifiedPush.unregister('default');
    } catch (e, s) {
      Logs().w('[Push] Unable to unregister from UnifiedPush', e, s);
    }
    await _upUnregistered('default');
    // The unregistration is ours, not a UnifiedPush event to wait out.
    upAction = false;
  }

  void openRoomFromNotification({bool newActivity = false}) {
    if (newActivity) _wentToRoomOnStartup = false;
    // ignore: unawaited_futures
    _flutterLocalNotificationsPlugin.getNotificationAppLaunchDetails().then((
      details,
    ) {
      if (_wentToRoomOnStartup) return;
      final response = launchResponseToOpen(details);
      if (response == null) return;
      _wentToRoomOnStartup = true;
      notificationTap(
        response,
        clients: clients,
        router: FluffyChatApp.router,
        l10n: l10n,
      );
    });
  }

  Future<void> _noFcmWarning() async {
    if (matrix == null) {
      return;
    }
    if (!warnsNoPush(
      firebaseLinked: firebaseEnabled,
      dismissed: AppSettings.showNoGoogle.value,
    )) {
      Logs().w('[Push] No push while Seam is closed');
      return;
    }
    await loadLocale();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (PlatformInfos.isAndroid) {
        onFcmError?.call(l10n!.noGoogleServicesWarning);
        return;
      }
      onFcmError?.call(l10n!.oopsPushError);
    });
  }

  /// Registers this iPhone's APNs token as the client's pusher at Seam's
  /// push gateway. iOS has neither UnifiedPush nor, in Seam, Firebase: the
  /// gateway talks to APNs directly, so the pushkey is the raw device token.
  Future<void> setupApplePush(Client client) async {
    const gatewayUrl = AppConfig.applePushGatewayUrl;
    if (gatewayUrl.isEmpty) {
      Logs().i('[Push] No Apple push gateway in this build, no pusher set');
      return;
    }
    final registration = await ApplePush.requestToken();
    if (registration == null) {
      Logs().w('[Push] iOS gave no APNs token');
      return;
    }
    await setupPusher(
      client: client,
      gatewayUrl: gatewayUrl,
      token: registration.token,
      appIdBase: AppConfig.applePushAppId(sandbox: registration.isSandbox),
    );
  }

  Future<void> setupFirebase(Client client) async {
    Logs().v('Setup firebase');
    // A build without Firebase, or without a gateway of its own to send FCM
    // pushes through, has only UnifiedPush.
    if (_androidPushRoute(hasDistributor: false) != AndroidPushRoute.firebase) {
      Logs().i('[Push] setupFirebase stops: Firebase route unavailable');
      await _noFcmWarning();
      return;
    }
    if (_fcmToken?.isEmpty ?? true) {
      if (PlatformInfos.isIOS) {
        //<GOOGLE_SERVICES>await firebase.requestPermission();
      }
      const max = 5;
      for (var i = 0; i < max; i++) {
        try {
          await Future.delayed(const Duration(seconds: 1));
          Logs().i('[Push] asking FCM for a token, try $i');
          //<GOOGLE_SERVICES>_fcmToken = await firebase.getToken();
          Logs().i('[Push] FCM token present=${_fcmToken?.isNotEmpty}');
          if (_fcmToken != null) break;
        } catch (e, s) {
          Logs().w(
            '[Push] cannot get token - try ($i/$max)',
            e,
            e is String ? null : s,
          );
        }
      }
      if (_fcmToken == null) {
        await _noFcmWarning();
        return;
      }
    }
    await setupPusher(
      client: client,
      gatewayUrl: AppSettings.pushNotificationsGatewayUrl.value,
      token: _fcmToken,
    );
  }

  Future<void> _newUpEndpoint(PushEndpoint newPushEndpoint, String i) async {
    final newEndpoint = newPushEndpoint.url;
    upAction = true;
    if (newEndpoint.isEmpty) {
      await _upUnregistered(i);
      return;
    }
    final choice = await chooseUnifiedPushGateway(newEndpoint);
    final endpoint = choice.gatewayUrl;
    Logs().i(
      '[Push] Gateway discovery for $newEndpoint: '
      '${choice.discovered ? 'ok' : 'failed'}'
      '${choice.private ? ' (private host)' : ''}',
    );
    Logs().i('[Push] UnifiedPush using endpoint $endpoint');

    // setupPusher replaces this device's FCM pusher, which has the same app
    // id, so the UnifiedPush pusher is the only one left.
    for (final client in clients) {
      await setupPusher(
        client: client,
        gatewayUrl: endpoint,
        token: newEndpoint,
      );
    }
    await AppSettings.unifiedPushEndpoint.setItem(newEndpoint);
    await AppSettings.unifiedPushRegistered.setItem(true);
  }

  /// Re-registers this device's UnifiedPush pusher when a private endpoint
  /// sits behind the public gateway, and logs whether discovery now succeeds.
  /// Runs at app start.
  Future<void> repairUnifiedPushPusher() async {
    final endpoint = AppSettings.unifiedPushEndpoint.value;
    if (!PlatformInfos.isAndroid ||
        !AppSettings.unifiedPushRegistered.value ||
        endpoint.isEmpty) {
      return;
    }
    try {
      final choice = await chooseUnifiedPushGateway(endpoint);
      Logs().i(
        '[Push] Gateway rediscovery for $endpoint: '
        '${choice.discovered ? 'ok' : 'failed'}'
        '${choice.private ? ' (private host)' : ''}',
      );
      for (final client in clients) {
        if (!client.isLogged()) continue;
        final pushers = await client.getPushers() ?? [];
        final broken = pushers.any(
          (p) =>
              p.pushkey == endpoint &&
              unifiedPushPusherNeedsRepair(
                endpoint: endpoint,
                pusherGatewayUrl: p.data.url.toString(),
              ),
        );
        if (!broken) continue;
        Logs().w(
          '[Push] Pusher for private endpoint $endpoint uses the public '
          'gateway, re-registering with ${choice.gatewayUrl}',
        );
        await setupPusher(
          client: client,
          gatewayUrl: choice.gatewayUrl,
          token: endpoint,
        );
      }
    } catch (e, s) {
      Logs().w('[Push] UnifiedPush pusher repair failed', e, s);
    }
  }

  Future<void> _upUnregistered(String i) async {
    upAction = true;
    Logs().i('[Push] Removing UnifiedPush endpoint...');
    await AppSettings.unifiedPushEndpoint.setItem(
      AppSettings.unifiedPushEndpoint.defaultValue,
    );
    await AppSettings.unifiedPushRegistered.setItem(false);
  }

  Future<void> _onUpMessage(PushMessage pushMessage, String i) async {
    final message = pushMessage.content;
    upAction = true;
    final data = Map<String, dynamic>.from(
      json.decode(utf8.decode(message))['notification'],
    );
    // UP may strip the devices list
    data['devices'] ??= [];
    await pushHelper(
      PushNotification.fromJson(data),
      clients: clients,
      l10n: l10n,
      activeRoomId: matrix?.activeRoomId,
      flutterLocalNotificationsPlugin: _flutterLocalNotificationsPlugin,
    );
  }
}

class UPFunctions extends UnifiedPushFunctions {
  final List<String> features = [
    /*list of features*/
  ];

  @override
  Future<String?> getDistributor() async {
    return await UnifiedPush.getDistributor();
  }

  @override
  Future<List<String>> getDistributors() async {
    return await UnifiedPush.getDistributors(features);
  }

  @override
  Future<void> registerApp(String instance) async {
    await UnifiedPush.register(instance: instance, features: features);
  }

  @override
  Future<void> saveDistributor(String distributor) async {
    await UnifiedPush.saveDistributor(distributor);
  }
}
