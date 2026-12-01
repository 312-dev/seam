// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';
import 'dart:io';

import 'package:http/http.dart' as http;
import 'package:matrix/matrix.dart';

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

  /// Anything else.
  other;

  static PushFailureCause of(Object error) => switch (error) {
    TimeoutException() => timeout,
    IOException() || http.ClientException() => network,
    MatrixException(error: MatrixError.M_UNKNOWN_TOKEN) => token,
    _ => other,
  };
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
