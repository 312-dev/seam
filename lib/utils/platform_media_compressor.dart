// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:fluffychat/utils/media_compression.dart';
import 'package:fluffychat/utils/platform_infos.dart';
import 'package:flutter/foundation.dart';
import 'package:image/image.dart' as img;
import 'package:light_compressor_v2/light_compressor_v2.dart';
import 'package:matrix/matrix.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

/// The [MediaCompressor] of this platform: LightCompressor (the system's
/// hardware encoder) on Android, iOS and macOS, the `ffmpeg` found on the
/// `PATH` on Windows and Linux, nothing for video on the web. Images and
/// GIFs are re-encoded in an isolate with the `image` package everywhere
/// but the web.
class PlatformMediaCompressor extends MediaCompressor {
  const PlatformMediaCompressor();

  static bool get _nativeVideo =>
      PlatformInfos.isMobile || PlatformInfos.isMacOS;

  static Future<String?>? _ffmpeg;

  /// The `ffmpeg` and `ffprobe` executables of a desktop with them
  /// installed, found once.
  static Future<String?> _findTool(String name) async {
    try {
      final result = await Process.run(Platform.isWindows ? 'where' : 'which', [
        name,
      ]);
      if (result.exitCode != 0) return null;
      final line = LineSplitter.split(result.stdout.toString()).firstOrNull;
      return line == null || line.trim().isEmpty ? null : line.trim();
    } catch (_) {
      return null;
    }
  }

  static Future<String?> get _ffmpegPath => _ffmpeg ??= _findTool('ffmpeg');

  @override
  Future<bool> supportsVideo() async {
    if (kIsWeb) return false;
    if (_nativeVideo) return true;
    return await _ffmpegPath != null;
  }

  @override
  Future<bool> supportsImage() async => !kIsWeb;

  @override
  Future<VideoProbe?> probeVideo(MatrixFile file, String? sourcePath) async {
    if (kIsWeb) return null;
    return _withSourcePath(file, sourcePath, (path) async {
      try {
        if (_nativeVideo) {
          final info = await LightCompressor().getMediaInfo(path);
          final shown = displayedSize(info.width, info.height, info.rotation);
          final duration = info.duration?.inMilliseconds;
          if (duration == null || shown.$1 == null || shown.$2 == null) {
            return null;
          }
          return (durationMs: duration, width: shown.$1!, height: shown.$2!);
        }
        final ffprobe = await _findTool('ffprobe');
        if (ffprobe == null) return null;
        final out = await Process.run(ffprobe, [
          '-v', 'error', '-select_streams', 'v:0', '-show_entries', //
          'stream=width,height:format=duration', '-of', 'json', path,
        ]);
        final json = jsonDecode(out.stdout.toString()) as Map;
        final stream = (json['streams'] as List).first as Map;
        final seconds = double.parse(
          (json['format'] as Map)['duration'].toString(),
        );
        return (
          durationMs: (seconds * 1000).round(),
          width: stream['width'] as int,
          height: stream['height'] as int,
        );
      } catch (e, s) {
        Logs().w('Unable to probe video', e, s);
        return null;
      }
    });
  }

  @override
  Future<double?> probeFrameRate(MatrixFile file, String? sourcePath) async {
    if (kIsWeb) return null;
    return _withSourcePath(file, sourcePath, (path) async {
      try {
        if (_nativeVideo) {
          return (await LightCompressor().getMediaInfo(path)).frameRate;
        }
        final ffprobe = await _findTool('ffprobe');
        if (ffprobe == null) return null;
        final out = await Process.run(ffprobe, [
          '-v', 'error', '-select_streams', 'v:0', '-show_entries', //
          'stream=avg_frame_rate', '-of', 'default=nw=1:nk=1', path,
        ]);
        final parts = out.stdout.toString().trim().split('/');
        final top = double.tryParse(parts.first);
        final bottom = parts.length > 1 ? double.tryParse(parts[1]) : 1;
        return top == null || bottom == null || bottom == 0
            ? null
            : top / bottom;
      } catch (e, s) {
        Logs().w('Unable to read the frame rate', e, s);
        return null;
      }
    });
  }

  /// A frame size with the rotation (degrees) applied.
  @visibleForTesting
  static (int?, int?) displayedSize(int? width, int? height, int? rotation) =>
      (rotation ?? 0) % 180 == 0 ? (width, height) : (height, width);

  /// Runs [body] with a file path holding [file]'s bytes: [sourcePath] when
  /// there is one, else a temporary copy that is deleted afterwards.
  static Future<T> _withSourcePath<T>(
    MatrixFile file,
    String? sourcePath,
    Future<T> Function(String path) body,
  ) async {
    if (sourcePath != null && sourcePath.isNotEmpty) {
      if (await File(sourcePath).exists()) return body(sourcePath);
    }
    final dir = await getTemporaryDirectory();
    final temp = File(
      p.join(
        dir.path,
        'seam_compress_${DateTime.now().microsecondsSinceEpoch}_${file.name}',
      ),
    );
    await temp.writeAsBytes(file.bytes);
    try {
      return await body(temp.path);
    } finally {
      unawaited(temp.delete().catchError((_) => temp));
    }
  }

  @override
  Future<MatrixVideoFile?> compressVideo(VideoCompressionRequest request) =>
      _withSourcePath(request.file, request.sourcePath, (path) async {
        final plan = request.plan;
        final name = _withMp4(request.file.name);
        final String? output;
        if (_nativeVideo) {
          output = await _compressNative(path, name, request);
        } else {
          output = await _compressFfmpeg(path, name, request);
        }
        if (output == null) return null;
        try {
          final bytes = await File(output).readAsBytes();
          return MatrixVideoFile(
            bytes: bytes,
            name: name,
            mimeType: 'video/mp4',
            width: plan.width,
            height: plan.height,
            duration: request.durationMs,
          );
        } finally {
          unawaited(File(output).delete().catchError((_) => File(output!)));
        }
      });

  static String _withMp4(String name) {
    final dot = name.lastIndexOf('.');
    return '${dot > 0 ? name.substring(0, dot) : name}.mp4';
  }

  Future<String?> _compressNative(
    String path,
    String name,
    VideoCompressionRequest request,
  ) async {
    final plan = request.plan;
    final subscription = LightCompressor().onProgressUpdated.listen(
      (percent) => request.onProgress(percent / 100),
    );
    try {
      final result = await LightCompressor().compressVideo(
        path: path,
        videoQuality: VideoQuality.medium,
        android: AndroidConfig(isSharedStorage: false),
        ios: IOSConfig(saveInGallery: false),
        video: Video(
          videoName: name,
          keepOriginalResolution: !plan.scaled,
          videoBitrateInMbps: plan.videoBitrate / 1000000,
          videoHeight: plan.scaled ? plan.height : null,
          videoWidth: plan.scaled ? plan.width : null,
          // Drops frames evenly when the source runs faster, and never
          // duplicates them; the pictures keep their pace.
          videoFps: plan.fps,
        ),
        audio: AudioConfig(bitrate: plan.audioBitrate),
        // The source may be under the plugin's own 2 Mbps floor and still
        // over the room's limit.
        isMinBitrateCheckEnabled: false,
      );
      if (result is OnSuccess) return result.destinationPath;
      Logs().w('Video compression did not succeed: $result');
      return null;
    } finally {
      await subscription.cancel();
    }
  }

  /// The `-vf` option of the ffmpeg run for [plan]: the scale and, only when
  /// the source runs faster than the plan's rate, the frame drop. Empty when
  /// there is nothing to do.
  @visibleForTesting
  static List<String> videoFilter(VideoCompressionPlan plan) {
    final filters = [
      if (plan.scaled) 'scale=${plan.width}:${plan.height}',
      // Only ever fewer frames, spread evenly, at the same speed.
      if (plan.fps != null &&
          (plan.sourceFps == null || plan.sourceFps! > plan.fps! + 0.5))
        'fps=${plan.fps}',
    ];
    return filters.isEmpty ? const [] : ['-vf', filters.join(',')];
  }

  Future<String?> _compressFfmpeg(
    String path,
    String name,
    VideoCompressionRequest request,
  ) async {
    final ffmpeg = await _ffmpegPath;
    if (ffmpeg == null) return null;
    final plan = request.plan;
    final dir = await getTemporaryDirectory();
    final output = p.join(
      dir.path,
      'seam_compressed_${DateTime.now().microsecondsSinceEpoch}.mp4',
    );
    final process = await Process.start(ffmpeg, [
      '-y', '-i', path, //
      '-c:v', 'libx264', '-preset', 'medium', //
      '-b:v', '${plan.videoBitrate}', '-maxrate', '${plan.videoBitrate}',
      '-bufsize', '${plan.videoBitrate * 2}', //
      ...videoFilter(plan),
      '-profile:v', 'high', '-level', '4.1', //
      '-c:a', 'aac', '-b:a', '${plan.audioBitrate}', //
      '-pix_fmt', 'yuv420p', '-movflags', '+faststart', //
      '-progress', 'pipe:1', '-nostats', output,
    ]);
    unawaited(process.stderr.drain<void>());
    final lines = process.stdout
        .transform(utf8.decoder)
        .transform(const LineSplitter());
    await for (final line in lines) {
      if (line.startsWith('out_time_us=')) {
        final micros = int.tryParse(line.substring('out_time_us='.length));
        if (micros != null && request.durationMs > 0) {
          request.onProgress(micros / 1000 / request.durationMs);
        }
      }
    }
    final code = await process.exitCode;
    if (code != 0) {
      Logs().w('ffmpeg exited with $code');
      return null;
    }
    return output;
  }

  @override
  Future<MatrixImageFile?> compressImage(
    ImageCompressionRequest request,
  ) async {
    final file = request.file;
    final result = await compute(
      _encodeToFit,
      _ImageJob(file.bytes, request.maxBytes, file.mimeType == 'image/gif'),
    );
    request.onProgress(1);
    if (result == null) return null;
    final gif = file.mimeType == 'image/gif';
    final dot = file.name.lastIndexOf('.');
    final base = dot > 0 ? file.name.substring(0, dot) : file.name;
    return MatrixImageFile(
      bytes: result.bytes,
      name: '$base.${gif ? 'gif' : 'jpg'}',
      mimeType: gif ? 'image/gif' : 'image/jpeg',
      width: result.width,
      height: result.height,
    );
  }
}

class _ImageJob {
  final Uint8List bytes;
  final int maxBytes;
  final bool gif;
  const _ImageJob(this.bytes, this.maxBytes, this.gif);
}

class _ImageResult {
  final Uint8List bytes;
  final int width;
  final int height;
  const _ImageResult(this.bytes, this.width, this.height);
}

/// Shrinks an image until it fits: JPEG at falling quality, then smaller
/// (a GIF keeps its frames and loses size and colours instead).
_ImageResult? _encodeToFit(_ImageJob job) {
  try {
    if (job.gif) {
      final animation = img.decodeGif(job.bytes);
      if (animation == null) return null;
      var scale = 1.0;
      for (var i = 0; i < 6; i++) {
        scale *= i == 0 ? 1 : 0.7;
        final frames = img.Image.from(animation, noAnimation: false);
        final resized = scale == 1
            ? frames
            : img.copyResize(
                frames,
                width: max(2, (animation.width * scale).round()),
              );
        final bytes = Uint8List.fromList(img.encodeGif(resized));
        if (bytes.length <= job.maxBytes) {
          return _ImageResult(bytes, resized.width, resized.height);
        }
      }
      return null;
    }
    final decoded = img.decodeImage(job.bytes);
    if (decoded == null) return null;
    for (final (scale, quality) in const [
      (1.0, 85),
      (1.0, 70),
      (0.75, 75),
      (0.5, 75),
      (0.35, 70),
      (0.25, 65),
    ]) {
      final resized = scale == 1.0
          ? decoded
          : img.copyResize(
              decoded,
              width: max(2, (decoded.width * scale).round()),
            );
      final bytes = Uint8List.fromList(
        img.encodeJpg(resized, quality: quality),
      );
      if (bytes.length <= job.maxBytes) {
        return _ImageResult(bytes, resized.width, resized.height);
      }
    }
  } catch (e, s) {
    Logs().w('Unable to shrink image', e, s);
  }
  return null;
}
