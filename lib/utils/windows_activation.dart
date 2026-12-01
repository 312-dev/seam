// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:convert';

import 'package:collection/collection.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:matrix/matrix.dart';

/// The `matrix:` link among [arguments], the command line Windows starts
/// Seam with when a link is opened, if any. Windows passes the URI itself
/// for a protocol the package declares; a toast activation (`-ToastActivated`)
/// or the startup task (`--hidden`) passes none.
String? matrixLinkFromArguments(Iterable<String> arguments) => arguments
    .firstWhereOrNull((argument) => Uri.tryParse(argument)?.scheme == 'matrix');

/// The arguments a second launch forwards (see windows/runner/activation.h):
/// each one in UTF-8, ended by a zero byte.
List<String> argumentsFromCopyData(Uint8List data) {
  final arguments = <String>[];
  var start = 0;
  for (var i = 0; i < data.length; i++) {
    if (data[i] != 0) continue;
    arguments.add(utf8.decode(data.sublist(start, i), allowMalformed: true));
    start = i + 1;
  }
  return arguments;
}

/// Hands the chat list the `matrix:` links Windows opens Seam with: the one
/// of its own start, and those of every later launch, which the runner
/// forwards to the running app before the second process exits (a second
/// instance never starts; see windows/runner/main.cpp).
abstract final class WindowsActivation {
  /// The channel the runner forwards a second launch's arguments on.
  static const channelName = 'dev.threeonetwo.seam/activation';

  static const _channel = MethodChannel(channelName);

  /// Links not yet opened, oldest first.
  static final _pending = <String>[];

  static void Function(String link)? _open;

  /// Takes the link of Seam's own start from [arguments] and listens for
  /// those of later launches.
  static void init(List<String> arguments) {
    _add(matrixLinkFromArguments(arguments));
    _channel.setMethodCallHandler((call) async {
      if (call.method != 'arguments') return;
      final forwarded = argumentsFromCopyData(call.arguments as Uint8List);
      Logs().i('A second launch forwarded ${forwarded.length} arguments');
      _add(matrixLinkFromArguments(forwarded));
    });
  }

  /// Opens links with [open] from now on, starting with any waiting.
  static void attach(void Function(String link) open) {
    _open = open;
    while (_pending.isNotEmpty && _open == open) {
      open(_pending.removeAt(0));
    }
  }

  /// Stops opening links with [open]; they wait for the next [attach].
  static void detach(void Function(String link) open) {
    if (_open == open) _open = null;
  }

  static void _add(String? link) {
    if (link == null) return;
    final open = _open;
    if (open == null) {
      _pending.add(link);
    } else {
      open(link);
    }
  }

  @visibleForTesting
  static void reset() {
    _pending.clear();
    _open = null;
    _channel.setMethodCallHandler(null);
  }
}
