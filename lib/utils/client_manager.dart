// SPDX-FileCopyrightText: 2019-Present Christian Kußowski
// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:collection/collection.dart';
import 'package:fluffychat/config/app_config.dart';
import 'package:fluffychat/config/setting_keys.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/utils/custom_http_client.dart';
import 'package:fluffychat/utils/custom_image_resizer.dart';
import 'package:fluffychat/utils/init_with_restore.dart';
import 'package:fluffychat/utils/last_event_keeper.dart';
import 'package:fluffychat/utils/matrix_features.dart';
import 'package:fluffychat/utils/media_auth_http_client.dart';
import 'package:fluffychat/utils/media_load_watch.dart';
import 'package:fluffychat/utils/merged_contacts/network_colors.dart';
import 'package:fluffychat/utils/network_error_log.dart';
import 'package:fluffychat/utils/notification_background_handler.dart';
import 'package:fluffychat/utils/notification_permission.dart';
import 'package:fluffychat/utils/platform_infos.dart';
import 'package:fluffychat/utils/room_kind.dart';
import 'package:fluffychat/utils/seam_client.dart';
import 'package:fluffychat/utils/session_token_refresh.dart';
import 'package:fluffychat/utils/windows_package.dart';
import 'package:fluffychat/utils/windows_toast_identity.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_vodozemac/flutter_vodozemac.dart' as vod;
import 'package:matrix/encryption/utils/key_verification.dart';
import 'package:matrix/matrix.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'matrix_sdk_extensions/flutter_matrix_dart_sdk_database/builder.dart';

abstract class ClientManager {
  static const String clientNamespace = 'im.fluffychat.store.clients';

  static Future<List<Client>> getClients({
    bool initialize = true,
    required SharedPreferences store,
  }) async {
    final clientNames = <String>{};
    try {
      final clientNamesList = store.getStringList(clientNamespace) ?? [];
      clientNames.addAll(clientNamesList);
    } catch (e, s) {
      Logs().w('Client names in store are corrupted', e, s);
      await store.remove(clientNamespace);
    }
    if (clientNames.isEmpty) {
      clientNames.add(PlatformInfos.appDisplayName);
      await store.setStringList(clientNamespace, clientNames.toList());
    }
    final clients = await Future.wait(
      clientNames.map((name) => createClient(name, store)),
    );
    if (initialize) {
      await Future.wait(
        clients.map(
          (client) => client
              .initWithRestore(
                onMigration: () async {
                  final l10n = await lookupL10n(
                    PlatformDispatcher.instance.locale,
                  );
                  sendInitNotification(
                    l10n.databaseMigrationTitle,
                    l10n.databaseMigrationBody,
                  );
                },
              )
              .catchError(
                (e, s) => Logs().e('Unable to initialize client', e, s),
              ),
        ),
      );
    }
    if (clients.length > 1 && clients.any((c) => !c.isLogged())) {
      final loggedOutClients = clients.where((c) => !c.isLogged()).toList();
      for (final client in loggedOutClients) {
        Logs().w(
          'Multi account is enabled but client ${client.userID} is not logged in. Removing...',
        );
        clientNames.remove(client.clientName);
        clients.remove(client);
      }
      await store.setStringList(clientNamespace, clientNames.toList());
    }
    return clients;
  }

  static Future<void> addClientNameToStore(
    String clientName,
    SharedPreferences store,
  ) async {
    final clientNamesList = store.getStringList(clientNamespace) ?? [];
    clientNamesList.add(clientName);
    await store.setStringList(clientNamespace, clientNamesList);
  }

  static Future<void> removeClientNameFromStore(
    String clientName,
    SharedPreferences store,
  ) async {
    final clientNamesList = store.getStringList(clientNamespace) ?? [];
    clientNamesList.remove(clientName);
    await store.setStringList(clientNamespace, clientNamesList);
  }

  static NativeImplementations get nativeImplementations => kIsWeb
      ? NativeImplementationsWebWorker(
          Uri.parse('native_executor.js'),
          timeout: const Duration(minutes: 1),
        )
      : _WatchedNativeImplementations(
          compute,
          vodozemacInit: () => vod.init(
            wasmPath:
                './assets/assets/vodozemac/${AppConfig.vodozemacVersion}/',
          ),
        );

  /// How this device verifies: emoji (numbers for clients without them),
  /// showing a QR code and answering a scanned one everywhere, and
  /// scanning where there is a camera to scan with (Android and iOS).
  static Set<KeyVerificationMethod> get verificationMethods => {
    KeyVerificationMethod.numbers,
    KeyVerificationMethod.emoji,
    KeyVerificationMethod.qrShow,
    KeyVerificationMethod.reciprocate,
    if (PlatformInfos.isMobile) KeyVerificationMethod.qrScan,
  };

  static Future<Client> createClient(
    String clientName,
    SharedPreferences store,
  ) async {
    final shareKeysWith = AppSettings.shareKeysWith.value;
    final enableSoftLogout = AppSettings.enableSoftLogout.value;

    late final SeamClient client;
    client = SeamClient(
      clientName,
      // Media downloads refresh an expired access token first.
      httpClient: MediaAuthHttpClient(
        CustomHttpClient.createHTTPClient(),
        () => client,
      ),
      verificationMethods: verificationMethods,
      // A reaction becomes a room's latest event, so the chat list can
      // preview it and count it as unread.
      roomPreviewLastEvents: {EventTypes.Reaction},
      importantStateEvents: <String>{
        // To make room emotes work
        'im.ponies.room_emotes',
        // To tell bridged chats from plain Matrix rooms (MatrixFeatures)
        ...RoomBridge.stateTypes,
        // To leave bridge bots out of names, counts and typing (RoomKind)
        RoomKind.functionalMembersType,
      },
      customImageResizer: PlatformInfos.supportsCustomImageResizer
          ? customImageResizer
          : null,
      // The level only gates printing: Logs() still records every event in
      // outputEvents for the in-app log viewer. Printing formats and writes
      // each line synchronously on the UI isolate, so release and profile
      // builds print warnings and errors only. On Android, LogcatMirror
      // writes info and above to logcat as "Seam" as well.
      logLevel: kReleaseMode || kProfileMode ? Level.warning : Level.verbose,
      database: await flutterMatrixSdkDatabaseBuilder(clientName),
      supportedLoginTypes: {
        AuthenticationTypes.password,
        AuthenticationTypes.sso,
      },
      nativeImplementations: nativeImplementations,
      defaultNetworkRequestTimeout: const Duration(minutes: 30),
      enableDehydratedDevices: true,
      shareKeysWith:
          ShareKeysWith.values.singleWhereOrNull(
            (share) => share.name == shareKeysWith,
          ) ??
          ShareKeysWith.all,
      onSoftLogout: enableSoftLogout ? refreshSessionLocked : null,
      sendTimelineEventTimeout: Duration(
        seconds: AppSettings.sendTimelineEventTimeout.value,
      ),
    );
    // Bridge bookkeeping in a limited sync must not replace a chat's preview.
    LastEventKeeper.attach(client);
    // The network colour picks follow the account across devices.
    NetworkColorSync.attach(client);
    // A failed sync says why in one line of the log.
    SyncErrorLog.attach(client);
    return client;
  }

  /// The toast identity on Windows: Seam's own AppUserModelID, with the name
  /// and icon Windows shows in a toast's header. On Windows it also removes
  /// the registrations Seam made under its earlier IDs.
  ///
  /// The packaged build (Microsoft Store) takes its toast name and icon from
  /// the package manifest, and the plugin shows its toasts under the
  /// package's own AppUserModelID rather than the one given here. The guid
  /// is the same in both builds: the manifest's toast activator CLSID must
  /// equal it (msix_config in pubspec.yaml).
  static WindowsInitializationSettings windowsNotificationSettings() {
    if (PlatformInfos.isWindows) {
      // ignore: discarded_futures
      retireOldToastIdentities();
    }
    return WindowsInitializationSettings(
      appName: AppSettings.applicationName.value,
      appUserModelId: AppConfig.seamApplicationId,
      guid: AppConfig.windowsNotificationGuid,
      // Windows reads the toast icon from the IconUri registered for the
      // AUMID, which the plugin only writes when given an absolute path. The
      // registry keeps that path, so it points at a copy outside the
      // install folder. The packaged build's icon is in its manifest.
      iconPath: PlatformInfos.isWindows && !WindowsPackage.isPackaged
          ? windowsToastIcon()
          : null,
    );
  }

  /// The app's handlers for taps on its notifications, once set.
  static DidReceiveNotificationResponseCallback? _onTap;
  static DidReceiveBackgroundNotificationResponseCallback? _onBackgroundTap;

  /// Initializes the notification plugin with the app's handlers for taps
  /// on its notifications.
  ///
  /// The plugin's initialize() replaces its handlers with the ones it is
  /// given, none included, so [sendInitNotification] passes these again.
  static Future<void> initializeNotificationTaps({
    required InitializationSettings settings,
    required DidReceiveNotificationResponseCallback onTap,
    DidReceiveBackgroundNotificationResponseCallback? onBackgroundTap,
  }) async {
    _onTap = onTap;
    _onBackgroundTap = onBackgroundTap;
    await FlutterLocalNotificationsPlugin().initialize(
      settings: settings,
      onDidReceiveNotificationResponse: onTap,
      onDidReceiveBackgroundNotificationResponse: onBackgroundTap,
    );
  }

  /// The settings [sendInitNotification] initializes the plugin with.
  /// Tests swap them, as the Windows ones register the toast identity.
  @visibleForTesting
  static InitializationSettings Function() initNotificationSettings = () =>
      InitializationSettings(
        android: const AndroidInitializationSettings('notifications_icon'),
        iOS: darwinInitializationSettings(),
        linux: LinuxInitializationSettings(
          defaultActionName: FluffyChatNotificationActions.open.name,
        ),
        windows: windowsNotificationSettings(),
        macOS: darwinInitializationSettings(),
      );

  static Future<void> sendInitNotification(String title, String body) async {
    final flutterLocalNotificationsPlugin = FlutterLocalNotificationsPlugin();

    // With the app's tap handlers, when set: without them, taps on every
    // notification after this would go unhandled until the app restarts.
    await flutterLocalNotificationsPlugin.initialize(
      settings: initNotificationSettings(),
      onDidReceiveNotificationResponse: _onTap,
      onDidReceiveBackgroundNotificationResponse: _onBackgroundTap,
    );

    if (kIsWeb &&
        WebFlutterLocalNotificationsPlugin().permissionStatus != .granted) {
      return;
    }

    await flutterLocalNotificationsPlugin.show(
      id: 0,
      title: title,
      body: body,
      notificationDetails: const NotificationDetails(
        android: AndroidNotificationDetails(
          'error_message',
          'Error Messages',
          importance: Importance.high,
          priority: Priority.max,
        ),
        iOS: DarwinNotificationDetails(sound: 'notification.caf'),
      ),
    );
  }
}

/// Decrypts attachments in a background isolate, marking the decryption as
/// a step of the media load it is made for (see [MediaLoadWatch]).
class _WatchedNativeImplementations extends NativeImplementationsIsolate {
  _WatchedNativeImplementations(super.compute, {super.vodozemacInit});

  @override
  Future<Uint8List?> decryptFile(
    EncryptedFile file, {
    bool retryInDummy = true,
  }) => MediaLoadWatch.during(
    'decrypt',
    () => super.decryptFile(file, retryInDummy: retryInDummy),
  );
}
