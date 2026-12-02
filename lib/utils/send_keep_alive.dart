// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:ui';

import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/utils/platform_infos.dart';
import 'package:fluffychat/utils/start_push_foreground_service.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:go_router/go_router.dart';
import 'package:matrix/matrix.dart';

/// What the notification of the sends in flight says.
@immutable
class SendKeepAliveState {
  /// The files of every send in flight.
  final int files;

  /// Of those, the files that are through, sent or failed.
  final int done;

  /// The route of the chat a tap on the notification opens: the chat of the
  /// newest send in flight.
  final String route;

  const SendKeepAliveState({
    required this.files,
    required this.done,
    required this.route,
  });

  @override
  bool operator ==(Object other) =>
      other is SendKeepAliveState &&
      other.files == files &&
      other.done == done &&
      other.route == route;

  @override
  int get hashCode => Object.hash(files, done, route);

  @override
  String toString() => 'SendKeepAliveState($done/$files, $route)';
}

/// What keeps the app running while files send: a platform's foreground
/// service and its notification.
abstract class SendKeepAliveHost {
  /// Holds the app with [state] shown: called when the first send begins
  /// and again whenever the state changes.
  Future<void> show(SendKeepAliveState state);

  /// Lets the app go: the last send ended.
  Future<void> hide();
}

/// Keeps attachments sending while the app is in the background, the
/// screen is off or another app is in front, for as long as the process
/// lives.
///
/// On Android a backgrounded process with nothing running in the
/// foreground is cached, and from Android 14 the cached apps freezer stops
/// it within seconds and drops its connections, which would stop a video
/// mid-compression or mid-upload. So while any send is in flight, Android
/// runs `SendingService` (android/app/src/main/kotlin/.../SendingService.kt),
/// a dataSync foreground service with a silent "Sending 2 files"
/// notification that opens the chat when tapped. It starts with the first
/// send and stops when the last one ends, whether it sent, failed or was
/// given up.
///
/// iOS suspends an app seconds after it leaves the screen. While any send is
/// in flight the app holds a background task (`SendingTask` in
/// ios/Runner/SendingTask.swift): a continued processing task where the
/// system has them, shown by the system with the same "Sending 2 files" and
/// its progress, and UIKit's short background task everywhere.
///
/// The web keeps what [ForegroundServices] does there; the desktop needs
/// nothing, its process keeps running in the background.
class SendKeepAlive {
  SendKeepAlive(this._host);

  /// The one every send goes through. Tests replace it.
  static SendKeepAlive instance = SendKeepAlive.forPlatform();

  /// One with this platform's host: the native one on Android and iOS
  /// (`SendingService`, `SendingTask`), the web's guard against closing the
  /// tab, and none on macOS and Windows, where the process stays alive with
  /// its window closed.
  factory SendKeepAlive.forPlatform() => SendKeepAlive(_platformHost());

  final SendKeepAliveHost? _host;
  final _sends = <_Send>[];

  /// The calls to the host, one after the other: a hide never overtakes
  /// the show before it.
  Future<void> _calls = Future.value();

  /// How many sends are in flight.
  int get sending => _sends.length;

  /// Completes once every call to the host made so far is done.
  @visibleForTesting
  Future<void> get settled => _calls;

  /// Runs [send], which sends [files] files to [room], with the app held
  /// running until it ends, however it ends. [send] calls the function it
  /// is given each time one of its files is through, for the progress
  /// shown.
  Future<T> hold<T>({
    required Room room,
    required int files,
    required Future<T> Function(void Function() fileDone) send,
  }) async {
    final entry = _Send(
      files,
      '/rooms/${room.id}?client=${room.client.clientName}',
    );
    _sends.add(entry);
    _publish();
    try {
      return await send(() {
        if (entry.done >= entry.files || !_sends.contains(entry)) return;
        entry.done++;
        _publish();
      });
    } finally {
      _sends.remove(entry);
      _publish();
    }
  }

  void _publish() {
    final host = _host;
    if (host == null) return;
    final state = _sends.isEmpty
        ? null
        : SendKeepAliveState(
            files: _sends.fold(0, (sum, send) => sum + send.files),
            done: _sends.fold(0, (sum, send) => sum + send.done),
            route: _sends.last.route,
          );
    _calls = _calls
        .then((_) => state == null ? host.hide() : host.show(state))
        .catchError((Object e, StackTrace s) {
          Logs().w('Unable to keep the app running while files send', e, s);
        });
  }

  /// Opens the chat whose sending notification was tapped (Android).
  static void listenForTaps(GoRouter router) {
    if (!PlatformInfos.isAndroid) return;
    _NativeSendingHost._channel.setMethodCallHandler((call) async {
      if (call.method != 'openRoute') return;
      final route = call.arguments;
      if (route is String && route.isNotEmpty) router.go(route);
    });
  }
}

class _Send {
  final int files;
  final String route;
  int done = 0;

  _Send(this.files, this.route);
}

SendKeepAliveHost? _platformHost() {
  if (PlatformInfos.isAndroid || PlatformInfos.isIOS) {
    return _NativeSendingHost();
  }
  if (ForegroundServices.platformSupported) return _ForegroundServicesHost();
  return null;
}

/// Android's `SendingService` and iOS's `SendingTask`, through the method
/// channel both answer.
class _NativeSendingHost implements SendKeepAliveHost {
  static const _channel = MethodChannel('chat.fluffy.fluffychat/sending');

  /// The strings in the device's language, English where Seam has none.
  Future<L10n> _strings() async {
    try {
      return await L10n.delegate.load(PlatformDispatcher.instance.locale);
    } catch (_) {
      return L10n.delegate.load(const Locale('en'));
    }
  }

  @override
  Future<void> show(SendKeepAliveState state) async {
    final l10n = await _strings();
    final started = await _channel.invokeMethod<bool>('show', {
      'title': l10n.sendingFilesNotification(state.files),
      'channelName': l10n.sendingFilesChannel,
      'files': state.files,
      'done': state.done,
      'route': state.route,
    });
    if (started == false) {
      Logs().w('The system refused to keep the app running for the send');
    }
  }

  @override
  Future<void> hide() => _channel.invokeMethod<void>('hide');
}

/// The web: a guard against closing the tab, under its own name among the
/// app's foreground services.
class _ForegroundServicesHost implements SendKeepAliveHost {
  static const _name = 'send_files';
  var _holding = false;

  @override
  Future<void> show(SendKeepAliveState state) async {
    if (_holding) return;
    _holding = true;
    await ForegroundServices.startService(_name);
  }

  @override
  Future<void> hide() async {
    if (!_holding) return;
    _holding = false;
    await ForegroundServices.stopService(_name);
  }
}
