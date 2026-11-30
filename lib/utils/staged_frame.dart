// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:typed_data';

/// A staged file that holds the picture its composer tile shows, so the
/// chat can show the message from it the moment it is sent.
abstract interface class StagedFrame {
  /// The encoded picture (a photo's thumbnail or a video's first frame), or
  /// null while it is not there yet.
  Uint8List? get frame;
}
