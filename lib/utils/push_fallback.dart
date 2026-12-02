// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:http/http.dart' as http;
import 'package:matrix/matrix.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// The steps of a push, as the log names the one that failed when a push
/// shows its notification without the message.
enum PushStep {
  loadClient('load client'),
  tokenRefresh('token refresh'),
  fetchEvent('fetch event'),
  decrypt('decrypt'),
  show('show');

  const PushStep(this.label);

  final String label;
}

/// Why a push showed its notification without the message.
enum PushFailureCause {
  /// The homeserver could not be reached: no network, a name that does not
  /// resolve, a connection cut off.
  network,

  /// The homeserver, or the push as a whole, took too long.
  timeout,

  /// The homeserver turned down the access token, which could not be
  /// refreshed.
  token,

  /// The message came but could not be decrypted.
  undecryptable,

  /// Anything else, which another try would not change.
  other;

  static PushFailureCause of(Object error) => switch (error) {
    TimeoutException() => timeout,
    IOException() || http.ClientException() => network,
    MatrixException(error: MatrixError.M_UNKNOWN_TOKEN) => token,
    _ => other,
  };

  /// Whether the notification is retried after the next sync that works.
  bool get retried => this != other;
}

/// [error] as a push's log line names it: its type, and a Matrix error's
/// code. Never its message, which can hold the request's address.
String pushErrorName(Object error) => error is MatrixException
    ? 'MatrixException ${error.errcode}'
    : '${error.runtimeType}';

/// The log line of a push shown without its message: the step that failed,
/// the error and its cause, and what was shown instead.
String pushFallbackLog({
  required PushStep step,
  required String error,
  required PushFailureCause cause,
  required String shown,
}) =>
    'Push fallback (${step.label} '
    '${cause == PushFailureCause.timeout ? 'timed out' : 'failed'}: '
    '$error, ${cause.name}) shown $shown';

/// A notification shown without its message, to retry once the homeserver
/// answers again.
class PushRetry {
  const PushRetry({
    required this.clientName,
    required this.notification,
    required this.notificationId,
    required this.line,
    required this.cause,
  });

  final String clientName;

  /// The push. Only its room and event are kept on disk, never its push key
  /// or what it carried of the message.
  final PushNotification notification;

  /// The notification that stands in for the message.
  final int notificationId;

  /// The stand-in's line in that notification's conversation, which the
  /// message takes the place of; null when the whole notification stands
  /// in for it, with the generic text.
  final ({DateTime time, String text})? line;

  final PushFailureCause cause;

  /// Whether [message] is the stand-in's line.
  bool standsIn(Message message) {
    final line = this.line;
    return line != null &&
        message.text == line.text &&
        message.timestamp.millisecondsSinceEpoch ==
            line.time.millisecondsSinceEpoch;
  }

  Map<String, Object?> toJson() {
    final line = this.line;
    return {
      'client': clientName,
      'room': notification.roomId,
      'event': notification.eventId,
      'id': notificationId,
      if (line != null) 'time': line.time.millisecondsSinceEpoch,
      if (line != null) 'text': line.text,
      'cause': cause.name,
    };
  }

  factory PushRetry.fromJson(Map<String, Object?> json) {
    final clientName = json['client'] as String;
    final time = json['time'] as int?;
    final text = json['text'] as String?;
    return PushRetry(
      clientName: clientName,
      notification: PushNotification(
        devices: [
          PushNotificationDevice(data: {'client_name': clientName}),
        ],
        roomId: json['room'] as String?,
        eventId: json['event'] as String?,
      ),
      notificationId: json['id'] as int,
      line: time == null || text == null
          ? null
          : (time: DateTime.fromMillisecondsSinceEpoch(time), text: text),
      cause: PushFailureCause.values.byName(json['cause'] as String),
    );
  }
}

/// Retries one notification shown without its message: the push helper's
/// fetches the message and shows it in the stand-in's place.
typedef PushRetryHandler =
    Future<void> Function(
      Client client,
      PushRetry retry,
      FlutterLocalNotificationsPlugin plugin,
    );

/// The notifications shown without their message, each retried once after
/// the next sync of its account that works: by then the homeserver answers
/// again, the access token has been refreshed, and the sync has brought the
/// keys a message may have lacked.
///
/// A sync that worked is the signal, rather than Android's view of the
/// network: a push can come in over a guest Wi-Fi that Android has
/// validated, Firebase reaching the phone, while the homeserver's name does
/// not resolve there. A WorkManager job waiting for a network would run at
/// once into the same failure and spend its one try. While the app is open
/// its sync loop does the syncing; a push handled in the background, with
/// no loop, syncs once itself after its own work (see `pushHelper`). The
/// notifications that wait are kept in the shared preferences, so after the
/// system stops the app they are retried once it starts again, for a push
/// or when opened.
class PushRetries {
  PushRetries(this._retry);

  /// Where the shared preferences keep the notifications that wait.
  static const storeKey = 'chat.fluffy.push_retries';

  /// At most this many wait; the oldest go first.
  static const maxWaiting = 50;

  final PushRetryHandler _retry;

  final _waiting = <PushRetry>[];
  final _syncs = <String, StreamSubscription<SyncUpdate>>{};
  final _runs = <String, Future<void>>{};
  Future<void>? _restored;
  FlutterLocalNotificationsPlugin? _plugin;

  /// Whether a notification of the account [clientName] waits.
  bool isWaiting(String clientName) =>
      _waiting.any((retry) => retry.clientName == clientName);

  /// Keeps [retry] of [client] until the client's next sync that works.
  Future<void> add(
    Client client,
    PushRetry retry,
    FlutterLocalNotificationsPlugin plugin,
  ) async {
    await _restore();
    _plugin = plugin;
    _waiting.add(retry);
    if (_waiting.length > maxWaiting) {
      _waiting.removeRange(0, _waiting.length - maxWaiting);
    }
    _watch(client);
    await _save();
  }

  /// Waits for the syncs of those of [clients] that have notifications
  /// waiting, as an earlier run of the app may have left them.
  Future<void> watch(
    Iterable<Client> clients,
    FlutterLocalNotificationsPlugin plugin,
  ) async {
    await _restore();
    _plugin = plugin;
    for (final client in clients) {
      if (isWaiting(client.clientName)) _watch(client);
    }
  }

  void _watch(Client client) => _syncs[client.clientName] ??= client
      .onSync
      .stream
      .listen((_) => run(client));

  /// Retries each notification of [client] that waits, once: each leaves
  /// the list before it is tried, whatever comes of it.
  Future<void> run(Client client) {
    final name = client.clientName;
    // The callback has a block body: the future it removes is the one it
    // completes, which must not wait for itself.
    return _runs[name] ??= _run(client).whenComplete(() {
      _runs.remove(name);
    });
  }

  /// The retries of the account [clientName] under way, if any.
  Future<void> running(String clientName) =>
      _runs[clientName] ?? Future.value();

  Future<void> _run(Client client) async {
    await _restore();
    final plugin = _plugin;
    if (plugin == null) return;
    final name = client.clientName;
    final due = _waiting.where((retry) => retry.clientName == name).toList();
    _waiting.removeWhere(due.contains);
    _syncs.remove(name)?.cancel();
    if (due.isEmpty) return;
    await _save();
    for (final retry in due) {
      try {
        await _retry(client, retry, plugin);
      } catch (e, s) {
        Logs().w('Push retry failed', e, s);
      }
    }
  }

  Future<void> _restore() => _restored ??= _read();

  Future<void> _read() async {
    try {
      final stored = (await SharedPreferences.getInstance()).getString(
        storeKey,
      );
      if (stored == null) return;
      for (final json in jsonDecode(stored) as List) {
        _waiting.add(PushRetry.fromJson(Map<String, Object?>.from(json)));
      }
    } catch (e, s) {
      Logs().w('Unable to read the notifications waiting for a retry', e, s);
    }
  }

  Future<void> _save() async {
    try {
      final store = await SharedPreferences.getInstance();
      if (_waiting.isEmpty) {
        await store.remove(storeKey);
        return;
      }
      await store.setString(
        storeKey,
        jsonEncode([for (final retry in _waiting) retry.toJson()]),
      );
    } catch (e, s) {
      Logs().w('Unable to keep the notifications waiting for a retry', e, s);
    }
  }

  /// Forgets everything, as a new start of the app would before it reads
  /// the shared preferences.
  @visibleForTesting
  void reset() {
    for (final sync in _syncs.values) {
      sync.cancel();
    }
    _syncs.clear();
    _waiting.clear();
    _runs.clear();
    _restored = null;
    _plugin = null;
  }
}
