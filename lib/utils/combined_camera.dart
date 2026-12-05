// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:cross_file/cross_file.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Apple's own camera with its Photo and Video switcher, which the
/// attachment panel's Camera entry opens on iOS: `capture` on the
/// `chat.fluffy.fluffychat/media_picker` channel, answered by
/// ios/Runner/MediaPickerChannel.swift. Other platforms choose between
/// photo and video in a sheet first and open image_picker's camera for it
/// (see `ChatController.openCameraChooserAction`).
abstract class CombinedCamera {
  /// The camera of this platform. Tests set [override].
  static CombinedCamera get instance => override ?? _channel;

  @visibleForTesting
  static CombinedCamera? override;

  static final _channel = ChannelCombinedCamera();

  /// The photo or video taken, or null when the user leaves the camera.
  /// Throws a [PlatformException] when the camera cannot open here
  /// (`no_camera`, `no_activity`) or what was taken could not be saved
  /// (`capture_failed`).
  Future<XFile?> capture();
}

class ChannelCombinedCamera extends CombinedCamera {
  static const _channel = MethodChannel('chat.fluffy.fluffychat/media_picker');

  @override
  Future<XFile?> capture() async {
    final taken = await _channel.invokeMapMethod<String, Object?>('capture');
    if (taken == null) return null;
    return XFile(
      taken['path'] as String,
      mimeType: taken['mimeType'] as String?,
      name: taken['name'] as String?,
    );
  }
}
