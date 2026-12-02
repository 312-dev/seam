// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';

import 'package:fluffychat/utils/platform_infos.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:matrix/matrix.dart';

/// Names the chat a gallery pick belongs to: the account and the merged
/// contact, or the room when it is not one. A pick is only ever staged in the
/// chat with the key it was opened for.
String pickOwnerKey({
  required String? userId,
  required String? contactId,
  required String roomId,
}) =>
    '${userId ?? ''}|${contactId == null ? 'room:$roomId' : 'contact:$contactId'}';

/// One photo or video the system gallery picker returned, not yet copied.
class PickedMedia {
  final String id;
  final String uri;
  final String? mimeType;
  final String? name;
  final int? size;

  const PickedMedia({
    required this.id,
    required this.uri,
    this.mimeType,
    this.name,
    this.size,
  });

  factory PickedMedia.fromMap(Map<Object?, Object?> map) => PickedMedia(
    id: map['id'] as String,
    uri: map['uri'] as String,
    mimeType: map['mimeType'] as String?,
    name: map['name'] as String?,
    size: (map['size'] as num?)?.toInt(),
  );
}

/// A small picture of a picked item, as the platform makes it.
class PickedThumbnail {
  final Uint8List bytes;
  final int width;
  final int height;

  const PickedThumbnail(this.bytes, this.width, this.height);
}

/// The gallery picker that answers as soon as the user has chosen, before
/// the chosen files are copied: the Android Photo Picker through
/// MediaPickerBridge.kt, and PHPickerViewController on iOS through
/// ios/Runner/MediaPickerChannel.swift. The composer shows each choice at
/// once, with its [thumbnail] when there is one, while [copy] brings it into
/// the app's cache.
abstract class EarlyMediaPicker {
  /// The picker of this platform, or null where there is none and the
  /// gallery goes through image_picker. Tests set [override].
  static EarlyMediaPicker? get instance =>
      override ??
      (PlatformInfos.isAndroid || PlatformInfos.isIOS ? _channel : null);

  @visibleForTesting
  static EarlyMediaPicker? override;

  static final _channel = ChannelEarlyMediaPicker();

  /// Opens the picker for the chat [owner] names (see [pickOwnerKey]). Empty
  /// when the user leaves it; null when it cannot open here (a chat bubble,
  /// or the picker failed to launch), which sends the caller to its
  /// fallback.
  Future<List<PickedMedia>?> pick({required String owner});

  /// A pick the app received while nothing waited for it (the Android
  /// activity was recreated while the picker was open), only when it was
  /// opened for [owner]; any other chat gets nothing and the pick is
  /// dropped. Always empty on iOS, where nothing recreates the app's page
  /// while the picker is open.
  Future<List<PickedMedia>> takeLost({required String owner});

  /// A thumbnail of [media], or null when none can be read. Android reads it
  /// without copying the item; iOS makes it from the copy once [copy] has
  /// it, since PHPicker gives nothing to read before that.
  Future<PickedThumbnail?> thumbnail(PickedMedia media);

  /// Copies [media] into the cache and returns the copy's path.
  /// [onProgress] hears how far it got and the total, in one unit (bytes on
  /// Android, thousandths on iOS); the total is null when unknown.
  /// Throws [PickCancelled] after [cancel] and [PickCopyFailed] when the
  /// item cannot be read.
  Future<String> copy(
    PickedMedia media, {
    required void Function(int copied, int? total) onProgress,
  });

  /// Stops [media]'s copy and deletes what it wrote, or deletes the copy
  /// when it is finished.
  Future<void> cancel(PickedMedia media);
}

class PickCancelled implements Exception {
  const PickCancelled();

  @override
  String toString() => 'PickCancelled';
}

class PickCopyFailed implements Exception {
  final String reason;
  const PickCopyFailed(this.reason);

  @override
  String toString() => 'PickCopyFailed($reason)';
}

class ChannelEarlyMediaPicker extends EarlyMediaPicker {
  static const _channel = MethodChannel('chat.fluffy.fluffychat/media_picker');

  final _progress = <String, void Function(int copied, int? total)>{};

  ChannelEarlyMediaPicker() {
    _channel.setMethodCallHandler((call) async {
      if (call.method != 'progress') return;
      final args = call.arguments as Map<Object?, Object?>;
      final total = (args['total'] as num?)?.toInt();
      _progress[args['id']]?.call(
        (args['copied'] as num).toInt(),
        total == null || total <= 0 ? null : total,
      );
    });
  }

  @override
  Future<List<PickedMedia>?> pick({required String owner}) async {
    try {
      final picked = await _channel.invokeListMethod<Map<Object?, Object?>>(
        'pick',
        {'owner': owner},
      );
      return [for (final item in picked ?? const []) PickedMedia.fromMap(item)];
    } on MissingPluginException {
      return null;
    } on PlatformException catch (e) {
      Logs().w('The gallery picker could not open', e);
      return null;
    }
  }

  @override
  Future<List<PickedMedia>> takeLost({required String owner}) async {
    try {
      final lost = await _channel.invokeListMethod<Map<Object?, Object?>>(
        'takeLost',
        {'owner': owner},
      );
      return [for (final item in lost ?? const []) PickedMedia.fromMap(item)];
    } on MissingPluginException {
      return const [];
    }
  }

  @override
  Future<PickedThumbnail?> thumbnail(PickedMedia media) async {
    try {
      final map = await _channel.invokeMapMethod<String, Object?>('thumbnail', {
        'uri': media.uri,
        'size': 512,
      });
      if (map == null) return null;
      return PickedThumbnail(
        map['bytes'] as Uint8List,
        map['width'] as int,
        map['height'] as int,
      );
    } on PlatformException {
      return null;
    }
  }

  @override
  Future<String> copy(
    PickedMedia media, {
    required void Function(int copied, int? total) onProgress,
  }) async {
    _progress[media.id] = onProgress;
    try {
      final path = await _channel.invokeMethod<String>('copy', {
        'id': media.id,
        'uri': media.uri,
        'name': media.name,
        'size': media.size,
      });
      return path!;
    } on PlatformException catch (e) {
      throw e.code == 'cancelled'
          ? const PickCancelled()
          : PickCopyFailed(e.message ?? e.code);
    } finally {
      _progress.remove(media.id);
    }
  }

  @override
  Future<void> cancel(PickedMedia media) =>
      _channel.invokeMethod<void>('cancel', {'id': media.id});
}
