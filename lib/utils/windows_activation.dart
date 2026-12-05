// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:convert';

import 'package:collection/collection.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:matrix/matrix.dart';
import 'package:mime/mime.dart';
import 'package:receive_sharing_intent/receive_sharing_intent.dart';

/// The `matrix:` link among [arguments], the command line Windows starts
/// Seam with when a link is opened, if any. Windows passes the URI itself
/// for a protocol the package declares; a toast activation (`-ToastActivated`)
/// or the startup task (`--hidden`) passes none.
String? matrixLinkFromArguments(Iterable<String> arguments) => arguments
    .firstWhereOrNull((argument) => Uri.tryParse(argument)?.scheme == 'matrix');

/// The arguments the runner adds for what the Windows share sheet hands the
/// packaged build (windows/runner/share_target.cpp): the shared text, the
/// link and one per file, in that order, each when there is one, and
/// [unreadable] for each item the runner could not read.
abstract final class SharedArguments {
  static const text = '--shared-text=';
  static const link = '--shared-link=';

  /// A file's full path.
  static const file = '--shared-file=';

  /// An item the runner could not read.
  static const unreadable = '--shared-unreadable';
}

/// What the Windows share sheet handed Seam, from [arguments], as the share
/// plugin reports a share on Android and iOS; empty for any other launch.
List<SharedMediaFile> sharedMediaFromArguments(Iterable<String> arguments) => [
  for (final argument in arguments)
    if (argument.startsWith(SharedArguments.text))
      SharedMediaFile(
        path: argument.substring(SharedArguments.text.length),
        type: SharedMediaType.text,
      )
    else if (argument.startsWith(SharedArguments.link))
      SharedMediaFile(
        path: argument.substring(SharedArguments.link.length),
        type: SharedMediaType.url,
      )
    else if (argument.startsWith(SharedArguments.file))
      _sharedFile(argument.substring(SharedArguments.file.length))
    else if (argument == SharedArguments.unreadable)
      SharedMediaFile(path: '', type: SharedMediaType.error),
];

SharedMediaFile _sharedFile(String path) {
  final mimeType = lookupMimeType(path);
  return SharedMediaFile(
    path: path,
    mimeType: mimeType,
    type: switch (mimeType?.split('/').first) {
      'image' => SharedMediaType.image,
      'video' => SharedMediaType.video,
      _ => SharedMediaType.file,
    },
  );
}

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

/// Hands the chat list what Windows starts Seam with: a `matrix:` link
/// opened, or a share from the Windows share sheet. Those of Seam's own
/// start, and those of every later launch, which the runner forwards to the
/// running app before the second process exits (a second instance never
/// starts; see windows/runner/main.cpp).
abstract final class WindowsActivation {
  /// The channel the runner forwards a second launch's arguments on.
  static const channelName = 'dev.threeonetwo.seam/activation';

  static const _channel = MethodChannel(channelName);

  static final _links = _Inbox<String>();
  static final _shares = _Inbox<List<SharedMediaFile>>();

  /// Takes the link or share of Seam's own start from [arguments] and
  /// listens for those of later launches.
  static void init(List<String> arguments) {
    _take(arguments);
    _channel.setMethodCallHandler((call) async {
      if (call.method != 'arguments') return;
      final forwarded = argumentsFromCopyData(call.arguments as Uint8List);
      Logs().i('A second launch forwarded ${forwarded.length} arguments');
      _take(forwarded);
    });
  }

  /// Opens links with [open] from now on, starting with any waiting.
  static void attach(void Function(String link) open) => _links.attach(open);

  /// Stops opening links with [open]; they wait for the next [attach].
  static void detach(void Function(String link) open) => _links.detach(open);

  /// Hands shares to [receive] from now on, starting with any waiting.
  static void attachShares(void Function(List<SharedMediaFile>) receive) =>
      _shares.attach(receive);

  /// Stops handing shares to [receive]; they wait for the next
  /// [attachShares].
  static void detachShares(void Function(List<SharedMediaFile>) receive) =>
      _shares.detach(receive);

  static void _take(List<String> arguments) {
    final link = matrixLinkFromArguments(arguments);
    if (link != null) _links.add(link);
    final shared = sharedMediaFromArguments(arguments);
    if (shared.isNotEmpty) _shares.add(shared);
  }

  @visibleForTesting
  static void reset() {
    _links.reset();
    _shares.reset();
    _channel.setMethodCallHandler(null);
  }
}

/// What arrived for a handler, oldest first, until one is attached.
class _Inbox<T> {
  final _pending = <T>[];

  void Function(T item)? _handler;

  void add(T item) {
    final handler = _handler;
    if (handler == null) {
      _pending.add(item);
    } else {
      handler(item);
    }
  }

  void attach(void Function(T item) handler) {
    _handler = handler;
    while (_pending.isNotEmpty && _handler == handler) {
      handler(_pending.removeAt(0));
    }
  }

  void detach(void Function(T item) handler) {
    if (_handler == handler) _handler = null;
  }

  void reset() {
    _pending.clear();
    _handler = null;
  }
}
