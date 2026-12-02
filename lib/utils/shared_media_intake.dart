// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';

import 'package:matrix/matrix.dart';
import 'package:receive_sharing_intent/receive_sharing_intent.dart';

/// Hands what other apps share with Seam to [handle], once each: what comes
/// while the app runs, and the share or link that launched the main window.
///
/// The plugin keeps the share that launched the window and hands it to every
/// getInitialMedia, and the chat list asks each time it is built, which
/// happens again whenever the app leaves a chat bubble. So a share is taken
/// out of the plugin before it is handled.
///
/// While [when] says no, a share is left in the plugin for another listener.
StreamSubscription<List<SharedMediaFile>> listenForSharedMedia(
  FutureOr<void> Function(List<SharedMediaFile> files) handle, {
  bool Function()? when,
}) {
  final plugin = ReceiveSharingIntent.instance;
  Future<void> take(List<SharedMediaFile> files) async {
    if (files.isEmpty || !(when?.call() ?? true)) return;
    final taken = List.of(files);
    await plugin.reset();
    await handle(taken);
  }

  final subscription = plugin.getMediaStream().listen(
    take,
    onError: (Object e, StackTrace s) =>
        Logs().w('Unable to receive shared media', e, s),
  );
  plugin.getInitialMedia().then(take);
  return subscription;
}
