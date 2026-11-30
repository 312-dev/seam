// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

/// Turns what the share plugin reports for an Android intent into share items.
library;

import 'package:cross_file/cross_file.dart';
import 'package:fluffychat/utils/share_items.dart';
import 'package:receive_sharing_intent/receive_sharing_intent.dart';

/// The shared items the app can use, and whether some could not be read.
class IncomingMedia {
  final List<ShareItem> items;

  /// Whether the plugin skipped at least one shared file it had no access to
  /// (see third_party/receive_sharing_intent/FLUFFYCHAT.md).
  final bool hadUnreadable;

  const IncomingMedia(this.items, {required this.hadUnreadable});
}

/// Maps [files] to share items, dropping the entries the plugin marked
/// [SharedMediaType.error].
IncomingMedia incomingMediaItems(List<SharedMediaFile> files) {
  var hadUnreadable = false;
  final items = <ShareItem>[];
  for (final file in files) {
    switch (file.type) {
      case SharedMediaType.error:
        hadUnreadable = true;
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
  return IncomingMedia(items, hadUnreadable: hadUnreadable);
}
