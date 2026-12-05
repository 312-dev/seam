// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

/// Turns what another app shared into share items: what the share plugin
/// reports on Android and iOS, and on Windows what `sharedMediaFromArguments`
/// reads from the runner's arguments.
library;

import 'package:cross_file/cross_file.dart';
import 'package:fluffychat/utils/matrix_link_route.dart';
import 'package:fluffychat/utils/share_items.dart';
import 'package:receive_sharing_intent/receive_sharing_intent.dart';

/// The shared items the app can use, and whether some could not be read.
class IncomingMedia {
  final List<ShareItem> items;

  /// Whether the plugin skipped at least one shared file it had no access to
  /// (see third_party/receive_sharing_intent/FLUFFYCHAT.md).
  final bool hadUnreadable;

  /// The matrix.to links among the incoming items. The plugin reports the
  /// address of every VIEW intent as a shared URL, so a link the app was
  /// opened with arrives here; it is something to open, not to share.
  final List<String> matrixLinks;

  const IncomingMedia(
    this.items, {
    required this.hadUnreadable,
    this.matrixLinks = const [],
  });
}

/// Maps [files] to share items, dropping the entries the plugin marked
/// [SharedMediaType.error].
IncomingMedia incomingMediaItems(List<SharedMediaFile> files) {
  var hadUnreadable = false;
  final items = <ShareItem>[];
  final matrixLinks = <String>[];
  for (final file in files) {
    switch (file.type) {
      case SharedMediaType.error:
        hadUnreadable = true;
      case SharedMediaType.url when isMatrixToLink(file.path):
        matrixLinks.add(file.path);
      case SharedMediaType.text || SharedMediaType.url:
        items.add(TextShareItem(file.path));
      case SharedMediaType.image ||
          SharedMediaType.video ||
          SharedMediaType.file:
        items.add(
          FileShareItem(
            XFile(
              file.path.replaceFirst('file://', ''),
              mimeType: file.mimeType,
            ),
          ),
        );
    }
  }
  return IncomingMedia(
    items,
    hadUnreadable: hadUnreadable,
    matrixLinks: matrixLinks,
  );
}
