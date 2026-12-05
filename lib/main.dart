// SPDX-FileCopyrightText: 2019-Present Christian Kußowski
// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';
import 'dart:isolate';
import 'dart:ui';

import 'package:collection/collection.dart';
import 'package:fluffychat/config/app_config.dart';
import 'package:fluffychat/debug/avatar_aa_lab.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/utils/app_zoom/app_zoom_controller.dart';
import 'package:fluffychat/utils/app_zoom/zoom_binding.dart';
import 'package:fluffychat/utils/car_app_bridge.dart';
import 'package:fluffychat/utils/chat_windows/backend.dart';
import 'package:fluffychat/utils/chat_windows/chat_windows.dart';
import 'package:fluffychat/utils/client_manager.dart';
import 'package:fluffychat/utils/dev_control/dev_control.dart';
import 'package:fluffychat/utils/dev_control/dev_control_flag.dart';
import 'package:fluffychat/utils/dynamic_primary_color.dart';
import 'package:fluffychat/utils/error_reporter.dart';
import 'package:fluffychat/utils/logcat_mirror.dart';
import 'package:fluffychat/utils/mac_window_chrome.dart';
import 'package:fluffychat/utils/notification_background_handler.dart';
import 'package:fluffychat/utils/platform_infos.dart';
import 'package:fluffychat/utils/start_push_foreground_service.dart';
import 'package:fluffychat/utils/windows_activation.dart';
import 'package:fluffychat/utils/windows_data_migration.dart';
import 'package:fluffychat/utils/windows_package.dart';
import 'package:fluffychat/utils/windows_shell.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_vodozemac/flutter_vodozemac.dart' as vod;
import 'package:just_audio_media_kit/just_audio_media_kit.dart';
import 'package:material_ui/material_ui.dart';
import 'package:matrix/matrix.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:universal_html/universal_html.dart' as web;
import 'package:video_player_media_kit/video_player_media_kit.dart';

import 'config/setting_keys.dart';
import 'utils/background_push.dart';
import 'widgets/fluffy_chat_app.dart';
import 'widgets/seam_startup.dart';

ReceivePort? mainIsolateReceivePort;

bool _vodozemacInitialized = false;

bool isIntegrationTest = false;

/// Logs() keeps every event in outputEvents (shown by the in-app log viewer)
/// and never drops any, so a long session grows it without bound. onLog runs
/// right after each event is appended; trimming in batches keeps the cost of
/// shifting the list to once per thousand events.
void _capLogHistory(LogEvent _) {
  final events = Logs().outputEvents;
  if (events.length > 5000) events.removeRange(0, 1000);
}

void main(List<String> args) => runZonedGuarded(() async {
  // Experiment branch only: the avatar anti-aliasing lab replaces the app in
  // a debug or profile build made with SEAM_AVATAR_AA_LAB=true.
  if (avatarAaLabRequested) return runAvatarAaLab();
  // Forward Flutter errors to global error reporter
  FlutterError.onError = (details) => Zone.current.handleUncaughtError(
    details.exception,
    details.stack ?? StackTrace.current,
  );

  isIntegrationTest = args.singleOrNull == 'integration_test';
  Logs().onLog = _capLogHistory;
  // Profile and release builds on Android also write info and above to
  // logcat as "Seam".
  LogcatMirror.install(previous: _capLogHistory);
  // The bundled font's licence, shown on the licences page as OFL requires.
  LicenseRegistry.addLicense(() async* {
    yield LicenseEntryWithLineBreaks(const [
      'Google Sans Flex',
    ], await rootBundle.loadString('assets/fonts/google_sans_flex/OFL.txt'));
  });
  // Where a notification button pressed while the app runs is handed over
  // (see notificationTapBackground). On iOS the app's own isolate also starts
  // when a button press launches the process, and it has to be the only one
  // that opens the account's database.
  if (PlatformInfos.isAndroid || PlatformInfos.isIOS) {
    final port = mainIsolateReceivePort = ReceivePort();
    IsolateNameServer.removePortNameMapping(AppConfig.mainIsolatePortName);
    IsolateNameServer.registerPortWithName(
      port.sendPort,
      AppConfig.mainIsolatePortName,
    );
    await waitForPushIsolateDone();
  }

  // Sanitize hash for OIDC:
  if (kIsWeb) {
    final hash = web.window.location.hash;
    if (hash.isNotEmpty && !hash.startsWith('/')) {
      web.window.location.hash = hash.replaceFirst('#', '#?');
    }
  }

  // Our background push shared isolate accesses flutter-internal things very early in the startup proccess
  // To make sure that the parts of flutter needed are started up already, we need to ensure that the
  // widget bindings are initialized already.
  // The desktop apps zoom as a browser does, which takes a binding of their
  // own; an integration test has its binding already.
  final zoomBinding = PlatformInfos.isDesktop && !isIntegrationTest
      ? ZoomWidgetsFlutterBinding.ensureInitialized()
      : null;
  if (zoomBinding == null) WidgetsFlutterBinding.ensureInitialized();

  // Seam keeps its data in a folder of its own on Windows: the Store build
  // in its package's folder, which starts empty, and the direct download
  // build in one whose first start copies what the folder FluffyChat shared
  // holds. Both are settled before anything opens them.
  if (PlatformInfos.isWindows) {
    await usePackageDataFolder();
    await migrateFluffyChatWindowsData();
  }

  final store = await AppSettings.init();
  AppZoomController.installForApp(zoomBinding);
  Logs().i('Welcome to ${AppSettings.applicationName.value} <3');

  kEnableMatrixSdkBenchmarks = AppSettings.benchmarksInLogs.value;

  if (!_vodozemacInitialized) {
    await vod.init(
      wasmPath: './assets/assets/vodozemac/${AppConfig.vodozemacVersion}/',
    );
    _vodozemacInitialized = true;
  }

  Logs().nativeColors = !PlatformInfos.isIOS;

  // If the app starts in detached mode, we assume that it is in
  // background fetch mode for processing push notifications. This is
  // currently only supported on Android.
  if (PlatformInfos.isAndroid &&
      AppLifecycleState.detached == WidgetsBinding.instance.lifecycleState) {
    await ForegroundServices.startService('background_push');

    final clients = await ClientManager.getClients(store: store);

    // Do not send online presences when app is in background fetch mode.
    for (final client in clients) {
      client.backgroundSync = false;
      client.syncPresence = PresenceType.offline;
    }

    // In the background fetch mode we do not want to waste ressources with
    // starting the Flutter engine but process incoming push notifications.
    BackgroundPush.clientOnly(clients);
    CarAppBridge.attach(clients);
    // To start the flutter engine afterwards we add an custom observer.
    WidgetsBinding.instance.addObserver(AppStarter(clients, store));
    Logs().i(
      '${AppSettings.applicationName.value} started in background-fetch mode. No GUI will be created unless the app is no longer detached.',
    );
    return;
  }

  final clients = await ClientManager.getClients(store: store);
  CarAppBridge.attach(clients);

  // Started in foreground mode.
  Logs().i(
    '${AppSettings.applicationName.value} started in foreground mode. Rendering GUI...',
  );
  await startGui(clients, store, args: args);
}, ErrorReporter.onFlutterError);

/// Start the flutter engine: the app once the pincode for the applock is
/// fetched and the first client's rooms are loaded, with the start screen
/// ([SeamStartup]) in front if that takes a moment.
Future<void> startGui(
  List<Client> clients,
  SharedPreferences store, {
  List<String> args = const [],
}) async {
  // Started first so the platform round trip overlaps the awaits below.
  final dynamicPrimaryColorFuture = loadDynamicPrimaryColor();

  // A constant, so builds without the flag drop the server entirely.
  if (kDevControlEnabled) {
    unawaited(
      startDevControl(
        port: kDevControlPort,
        go: FluffyChatApp.router.go,
        location: () => FluffyChatApp
            .router
            .routerDelegate
            .currentConfiguration
            .uri
            .toString(),
      ),
    );
  }

  if (PlatformInfos.isLinux || PlatformInfos.isWindows) {
    try {
      JustAudioMediaKit.ensureInitialized();
    } catch (e, s) {
      Logs().w('Unable to initialize media_kit, audio playback disabled', e, s);
    }
  }
  // video_player has no Windows implementation of its own.
  if (PlatformInfos.isWindows) {
    VideoPlayerMediaKit.ensureInitialized(windows: true);
  }

  if (PlatformInfos.isWindows) {
    final l10n = await lookupL10n(
      PlatformDispatcher.instance.locale,
    ).catchError((_) => lookupL10n(const Locale('en')));
    await WindowsDesktop.init(args, l10n);
    // A matrix: link or a share Windows started Seam with opens once the
    // chat list shows.
    WindowsActivation.init(args);
  }
  if (PlatformInfos.isWindows || PlatformInfos.isMacOS) {
    ChatWindows.instance.backend = await createChatWindowBackend();
  }

  // Before the first frame, so the app never draws under the window buttons.
  if (PlatformInfos.isMacOS) await MacWindowChrome.init();

  // Whether the app draws the title bar, which its layout depends on.
  if (PlatformInfos.isLinux) await initLinuxTitleBar();

  Future<Widget> loadApp() async {
    // Fetch the pin for the applock if existing for mobile applications.
    String? pin;
    var useBiometrics = false;
    if (PlatformInfos.supportsAppLock) {
      try {
        pin = await const FlutterSecureStorage().read(
          key: 'chat.fluffy.app_lock',
        );
        useBiometrics =
            (await const FlutterSecureStorage().read(
              key: 'chat.fluffy.use_biometrics',
            )) ==
            'true';
      } catch (e, s) {
        Logs().d('Unable to read PIN from Secure storage', e, s);
      }
    }

    // Preload first client
    final firstClient = clients.firstOrNull;
    await firstClient?.roomsLoading;
    await firstClient?.accountDataLoading;

    final dynamicPrimaryColor = await dynamicPrimaryColorFuture;

    return FluffyChatApp(
      clients: clients,
      appLockSettings: (pincode: pin, useBiometrics: useBiometrics),
      store: store,
      dynamicPrimaryColor: dynamicPrimaryColor,
    );
  }

  await SeamStartup.run(loadApp());
}

/// Watches the lifecycle changes to start the application when it
/// is no longer detached.
class AppStarter with WidgetsBindingObserver {
  final List<Client> clients;
  final SharedPreferences store;
  bool guiStarted = false;

  AppStarter(this.clients, this.store);

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (guiStarted) return;
    if (state == AppLifecycleState.detached) return;

    Logs().i(
      '${AppSettings.applicationName.value} switches from the detached background-fetch mode to ${state.name} mode. Rendering GUI...',
    );
    // Switching to foreground mode needs to reenable send online sync presence.
    for (final client in clients) {
      client.backgroundSync = true;
      client.syncPresence = PresenceType.online;
    }
    startGui(clients, store);
    // We must make sure that the GUI is only started once.
    guiStarted = true;
  }
}
