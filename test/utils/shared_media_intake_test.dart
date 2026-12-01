// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';

import 'package:fluffychat/utils/shared_media_intake.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:receive_sharing_intent/receive_sharing_intent.dart';

/// The chat list listens for shares each time it is built, which happens
/// again whenever the app leaves a chat bubble. The share that launched the
/// main window, which the plugin keeps, must be handled once.
void main() {
  final link = SharedMediaFile(
    path: 'https://matrix.to/#/!room:x',
    type: SharedMediaType.url,
  );

  test('the share that launched the window is handled once, '
      'however often the chat list is built', () async {
    final incoming = StreamController<List<SharedMediaFile>>();
    ReceiveSharingIntent.setMockValues(
      initialMedia: [link],
      mediaStream: incoming.stream.asBroadcastStream(),
    );
    final handled = <List<SharedMediaFile>>[];
    for (var built = 0; built < 3; built++) {
      final subscription = listenForSharedMedia(handled.add);
      await pumpEventQueue();
      await subscription.cancel();
    }
    expect(handled, hasLength(1));
    expect(handled.single.single.path, link.path);
    await incoming.close();
  });

  test('a share that comes while the app runs is handled, and is not '
      'handled again when the chat list is built anew', () async {
    final incoming = StreamController<List<SharedMediaFile>>.broadcast();
    ReceiveSharingIntent.setMockValues(
      initialMedia: [],
      mediaStream: incoming.stream,
    );
    final handled = <List<SharedMediaFile>>[];
    final first = listenForSharedMedia(handled.add);
    incoming.add([link]);
    await pumpEventQueue();
    await first.cancel();
    final second = listenForSharedMedia(handled.add);
    await pumpEventQueue();
    await second.cancel();
    expect(handled, hasLength(1));
    await incoming.close();
  });
}
