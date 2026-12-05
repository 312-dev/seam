// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:crypto/crypto.dart';
import 'package:fluffychat/utils/platform_infos.dart';
import 'package:fluffychat/widgets/mxc_image.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:light_compressor_v2/light_compressor_v2.dart';
import 'package:matrix/matrix.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';
import 'package:path_provider/path_provider.dart';

/// How bright a frame is on average, from 0 (black) to 255, given its
/// [rgba] pixels.
double meanLuma(Uint8List rgba) {
  final pixels = rgba.length ~/ 4;
  if (pixels == 0) return 0;
  var sum = 0.0;
  for (var i = 0; i < pixels * 4; i += 4) {
    sum += 0.2126 * rgba[i] + 0.7152 * rgba[i + 1] + 0.0722 * rgba[i + 2];
  }
  return sum / pixels;
}

/// Frames darker than this on average count as black: a fade-in or a
/// black lead-in, no use as a poster.
const blackFrameLuma = 14.0;

/// Where in a video to look for its poster frame, in milliseconds: one
/// second in, then later, then the very first frame. A clip shorter than a
/// position is read at its end by the platform.
const posterPositionsMs = [1000, 3000, 0];

/// The first frame from [grab] at one of [positions] that [isBlack] does not
/// call black, or null when there is none: a black still would show as a
/// solid black square, where the video's placeholder shows what it is.
/// [grab] answers null for a frame it cannot make.
Future<Uint8List?> pickPosterFrame({
  required Future<Uint8List?> Function(int positionMs) grab,
  required Future<bool> Function(Uint8List frame) isBlack,
  List<int> positions = posterPositionsMs,
}) async {
  for (final position in positions) {
    final frame = await grab(position);
    if (frame == null || frame.isEmpty) continue;
    if (!await isBlack(frame)) return frame;
  }
  return null;
}

/// Makes a still image of a video: for video messages that arrive without
/// a thumbnail, which bridges commonly send, and for a video staged in the
/// composer. A message's still is cut from the video's file (see
/// VideoPrefetcher, which fetches the file) and kept as a JPEG on disk by
/// the video's address and in the media cache by event, so this happens
/// once per video; a staged video's still is read from its file and kept in
/// memory.
///
/// The frame is cut by LightCompressor on Android and iOS, by AVFoundation
/// on macOS (macos/Runner/VideoPosterChannel.swift answers `_channel`) and by
/// mpv through media_kit on Windows.
abstract class VideoPoster {
  static bool get isSupported =>
      PlatformInfos.isMobile ||
      PlatformInfos.isWindows ||
      PlatformInfos.isMacOS;

  /// macOS: `frame` takes `path` and `positionMs` and answers a JPEG of the
  /// frame there, or fails when the file has none.
  static const _channel = MethodChannel('chat.fluffy.fluffychat/video_poster');

  /// Replaces the frame grab in tests: the poster for the file at the path.
  @visibleForTesting
  static Future<Uint8List?> Function(String path)? debugExtract;

  /// Replaces the directory of the stills on disk in tests.
  @visibleForTesting
  static Directory? debugDirectory;

  static final Map<String, Future<Uint8List?>> _files = {};

  /// The still of the video file at [path], or null when none can be made.
  static Future<Uint8List?> forFile(String path) =>
      _files[path] ??= _extract(path).then((bytes) {
        if (bytes != null) _read[path] = bytes;
        return bytes;
      });

  static final Map<String, Uint8List> _read = {};

  /// The still of the video file at [path] if [forFile] has made it by now.
  static Uint8List? peek(String path) => _read[path];

  static String _memoryKey(Event event) => 'poster:${event.eventId}';

  /// [event]'s still when the media cache holds it.
  static Uint8List? cached(Event event) =>
      MxcImage.cachedBytes(event.room.id, _memoryKey(event));

  static Future<File> _diskFile(Event event) async {
    final directory =
        debugDirectory ??
        Directory(
          '${(await getTemporaryDirectory()).path}'
          '${Platform.pathSeparator}video_posters',
        );
    final key = sha256
        .convert(
          utf8.encode(event.attachmentMxcUrl?.toString() ?? event.eventId),
        )
        .toString();
    return File('${directory.path}${Platform.pathSeparator}$key.jpg');
  }

  /// [event]'s still from the media cache or the disk, never from the
  /// network: null when none was made yet, or the one on disk is black (an
  /// older version kept a black still when it found nothing better).
  static Future<Uint8List?> stored(Event event) async {
    final memory = cached(event);
    if (memory != null) return memory;
    try {
      final file = await _diskFile(event);
      if (!await file.exists()) return null;
      final bytes = await file.readAsBytes();
      if (bytes.isEmpty || await _isBlack(bytes)) return null;
      _remember(event, bytes);
      return bytes;
    } catch (e, s) {
      Logs().d('Unable to read the poster of ${event.eventId}', e, s);
      return null;
    }
  }

  /// Cuts [event]'s still from its video file at [path] and stores it.
  /// Null when none can be made.
  static Future<Uint8List?> fromFile(Event event, String path) async {
    final bytes = await _extract(path);
    if (bytes == null) return null;
    _remember(event, bytes);
    try {
      final file = await _diskFile(event);
      await file.parent.create(recursive: true);
      await file.writeAsBytes(bytes);
    } catch (e, s) {
      Logs().d('Unable to keep the poster of ${event.eventId}', e, s);
    }
    return bytes;
  }

  static void _remember(Event event, Uint8List bytes) => MxcImage.prime(
    cacheName: event.room.id,
    cacheKey: _memoryKey(event),
    bytes: bytes,
  );

  static Future<Uint8List?> _extract(String path) async {
    final override = debugExtract;
    if (override != null) return override(path);
    if (!isSupported || path.isEmpty) return null;
    try {
      final bytes = await pickPosterFrame(
        grab: (position) => PlatformInfos.isMobile
            ? _mobileFrame(path, position)
            : PlatformInfos.isMacOS
            ? _macFrame(path, position)
            : _desktopFrame(path, position),
        isBlack: _isBlack,
      );
      return bytes == null || bytes.isEmpty ? null : bytes;
    } catch (e, s) {
      Logs().w('Unable to make a poster for a video', e, s);
      return null;
    }
  }

  static Future<bool> _isBlack(Uint8List frame) async {
    ui.Codec? codec;
    ui.Image? image;
    try {
      codec = await ui.instantiateImageCodec(frame, targetWidth: 16);
      image = (await codec.getNextFrame()).image;
      final data = await image.toByteData();
      return data != null &&
          meanLuma(data.buffer.asUint8List()) < blackFrameLuma;
    } catch (_) {
      return false;
    } finally {
      image?.dispose();
      codec?.dispose();
    }
  }

  static Future<Uint8List?> _mobileFrame(String path, int positionMs) async {
    final thumbnailPath = await LightCompressor().getVideoThumbnail(
      path,
      positionInMs: positionMs,
      quality: 80,
    );
    final file = File(thumbnailPath);
    try {
      return await file.readAsBytes();
    } finally {
      try {
        await file.delete();
      } on FileSystemException {
        // Left for the system to clear.
      }
    }
  }

  static Future<Uint8List?> _macFrame(String path, int positionMs) async {
    try {
      return await _channel.invokeMethod<Uint8List>('frame', {
        'path': path,
        'positionMs': positionMs,
      });
    } on PlatformException catch (e) {
      Logs().d('No video frame at $positionMs ms: ${e.code} ${e.message}');
      return null;
    }
  }

  /// Opens the video muted and paused, seeks to [positionMs] and grabs the
  /// frame mpv draws there.
  static Future<Uint8List?> _desktopFrame(String path, int positionMs) async {
    final player = Player();
    try {
      final controller = VideoController(player);
      await player.setVolume(0);
      await player.open(Media(Uri.file(path).toString()), play: false);
      await controller.waitUntilFirstFrameRendered.timeout(
        const Duration(seconds: 10),
      );
      if (positionMs > 0) {
        await player.seek(Duration(milliseconds: positionMs));
        // mpv draws the frame at the new position a moment after the seek.
        await Future<void>.delayed(const Duration(milliseconds: 300));
      }
      return await player.screenshot(format: 'image/jpeg');
    } finally {
      await player.dispose();
    }
  }
}
