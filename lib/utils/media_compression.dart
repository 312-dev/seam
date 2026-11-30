// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:math';

import 'package:matrix/matrix.dart';

/// The share of a room's size limit a compressed file aims at, leaving room
/// for container overhead and for an encoder that overshoots its bitrate.
const double compressionBudgetFraction = 0.92;

/// The audio bitrate of a compressed video, in bits per second.
const int compressionAudioBitrate = 96000;

/// The video bitrate below which a picture is not worth sending, in bits per
/// second. A clip that needs less than this to fit is refused instead.
const int minimumVideoBitrate = 100000;

/// Frame heights a video steps down through, from the tallest. The side a
/// rung names is the short one, so a portrait clip is as wide as a landscape
/// one is tall.
const List<int> resolutionLadder = [1080, 720, 480, 360];

/// Bits per pixel per frame a rung needs at 30 frames a second to look
/// acceptable; a rung is used only while the bitrate on offer covers it.
const double _bitsPerPixel = 0.04;

/// How a video is re-encoded to fit a room's size limit.
class VideoCompressionPlan {
  /// Target video bitrate in bits per second.
  final int videoBitrate;

  /// Target audio bitrate in bits per second.
  final int audioBitrate;

  /// The output frame size as shown (rotation applied).
  final int width;
  final int height;

  /// Whether the output is smaller than the source frame.
  final bool scaled;

  const VideoCompressionPlan({
    required this.videoBitrate,
    required this.audioBitrate,
    required this.width,
    required this.height,
    required this.scaled,
  });

  @override
  String toString() =>
      'VideoCompressionPlan(${videoBitrate}bps + ${audioBitrate}bps audio, '
      '${width}x$height${scaled ? ', scaled' : ''})';
}

int _even(num value) {
  final rounded = value.round();
  return max(2, rounded.isEven ? rounded : rounded - 1);
}

/// The first rung of [resolutionLadder] not above [maxShortSide] and the
/// source's own short side that [videoBitrate] pays for; the lowest rung
/// when none does. Returns null when [videoBitrate] is below
/// [minimumVideoBitrate].
VideoCompressionPlan? _planAtBitrate({
  required int videoBitrate,
  required int audioBitrate,
  required int width,
  required int height,
  int? maxShortSide,
}) {
  if (videoBitrate < minimumVideoBitrate) return null;
  final short = min(width, height);
  final ceiling = min(short, maxShortSide ?? short);

  (int, int) sizeAt(int shortSide) => shortSide >= short
      ? (width, height)
      : width <= height
      ? (_even(shortSide), _even(height * shortSide / width))
      : (_even(width * shortSide / height), _even(shortSide));

  // The source's own size first (when it is within the ceiling), then each
  // rung under it.
  final candidates = <int>[
    if (short <= ceiling) short,
    for (final rung in resolutionLadder)
      if (rung < short && rung <= ceiling) rung,
  ];
  if (candidates.isEmpty) candidates.add(ceiling);
  for (final candidate in candidates) {
    final (w, h) = sizeAt(candidate);
    if (videoBitrate >= w * h * 30 * _bitsPerPixel) {
      return VideoCompressionPlan(
        videoBitrate: videoBitrate,
        audioBitrate: audioBitrate,
        width: w,
        height: h,
        scaled: w != width || h != height,
      );
    }
  }
  final (w, h) = sizeAt(candidates.last);
  return VideoCompressionPlan(
    videoBitrate: videoBitrate,
    audioBitrate: audioBitrate,
    width: w,
    height: h,
    scaled: w != width || h != height,
  );
}

/// Plans re-encoding a [width] x [height] video of [durationMs] into
/// [maxBytes]: the bitrate that lands at [compressionBudgetFraction] of the
/// limit with [audioBitrate] audio, at the tallest resolution that bitrate
/// supports. Returns null when the clip cannot fit even at the lowest
/// resolution, or when it lacks the duration or size to plan from.
VideoCompressionPlan? planVideoCompression({
  required int maxBytes,
  required int durationMs,
  required int width,
  required int height,
  int audioBitrate = compressionAudioBitrate,
}) {
  if (maxBytes <= 0 || durationMs <= 0 || width <= 0 || height <= 0) {
    return null;
  }
  final budgetBits = maxBytes * compressionBudgetFraction * 8;
  final total = budgetBits * 1000 / durationMs;
  return _planAtBitrate(
    videoBitrate: (total - audioBitrate).floor(),
    audioBitrate: audioBitrate,
    width: width,
    height: height,
  );
}

/// The plan for a second pass after [previous] produced [resultBytes], still
/// over [maxBytes]: the video bitrate cut by the overshoot (with a 5 percent
/// margin), at a resolution no taller than before. Null when that would be
/// below [minimumVideoBitrate].
VideoCompressionPlan? planVideoRetry(
  VideoCompressionPlan previous, {
  required int resultBytes,
  required int maxBytes,
  required int durationMs,
  required int sourceWidth,
  required int sourceHeight,
}) {
  if (resultBytes <= 0) return null;
  final budget = maxBytes * compressionBudgetFraction;
  return _planAtBitrate(
    videoBitrate: (previous.videoBitrate * budget / resultBytes * 0.95).floor(),
    audioBitrate: previous.audioBitrate,
    width: sourceWidth,
    height: sourceHeight,
    maxShortSide: min(previous.width, previous.height),
  );
}

/// What a video's container says about it.
typedef VideoProbe = ({int durationMs, int width, int height});

/// One video encode: [plan] applied to [file], whose bytes are also at
/// [sourcePath] when it came from a file on disk.
class VideoCompressionRequest {
  final MatrixFile file;
  final String? sourcePath;
  final VideoCompressionPlan plan;
  final int durationMs;

  /// Reports the encode's progress from 0 to 1.
  final void Function(double progress) onProgress;

  const VideoCompressionRequest({
    required this.file,
    required this.sourcePath,
    required this.plan,
    required this.durationMs,
    required this.onProgress,
  });
}

/// One image re-encode that must land at or under [maxBytes].
class ImageCompressionRequest {
  final MatrixFile file;
  final int maxBytes;
  final void Function(double progress) onProgress;

  const ImageCompressionRequest({
    required this.file,
    required this.maxBytes,
    required this.onProgress,
  });
}

/// Re-encodes media smaller. The platform's is in
/// `platform_media_compressor.dart`; tests substitute their own.
abstract class MediaCompressor {
  const MediaCompressor();

  /// Whether this platform can re-encode video.
  Future<bool> supportsVideo();

  /// Whether this platform can re-encode images and GIFs.
  Future<bool> supportsImage();

  /// The duration and frame size of [file], when it does not carry them.
  Future<VideoProbe?> probeVideo(MatrixFile file, String? sourcePath) async =>
      null;

  /// Encodes the video as MP4 per the request's plan, or returns null when
  /// it cannot.
  Future<MatrixVideoFile?> compressVideo(VideoCompressionRequest request);

  /// Encodes the image or GIF at or under the request's size, or returns
  /// null when it cannot.
  Future<MatrixImageFile?> compressImage(ImageCompressionRequest request);
}

/// Re-encodes [file], a video or an image, to fit [maxBytes], or returns
/// null when it cannot: no compressor support, no plan that fits (a clip too
/// long), a failed encode, or a result still over the limit after the one
/// retry a video gets.
///
/// [onStart] runs once, when an encode is about to begin; [onProgress]
/// reports 0 to 1 across all passes, never going back.
Future<MatrixFile?> compressMediaToFit({
  required MediaCompressor compressor,
  required MatrixFile file,
  required int maxBytes,
  String? sourcePath,
  void Function()? onStart,
  void Function(double progress)? onProgress,
}) async {
  Logs().w(
    '[media] compress: ${file.runtimeType} ${file.bytes.length} bytes '
    '(${file.mimeType}) to fit $maxBytes bytes, '
    'source on disk: ${sourcePath != null}',
  );
  try {
    if (file is MatrixVideoFile) {
      return await _compressVideoToFit(
        compressor,
        file,
        maxBytes,
        sourcePath,
        onStart,
        onProgress,
      );
    }
    if (file is MatrixImageFile) {
      if (!await compressor.supportsImage()) {
        Logs().w('[media] compress: no image compression on this platform');
        return null;
      }
      onStart?.call();
      final result = await compressor.compressImage(
        ImageCompressionRequest(
          file: file,
          maxBytes: (maxBytes * compressionBudgetFraction).floor(),
          onProgress: (p) => onProgress?.call(p.clamp(0.0, 1.0)),
        ),
      );
      Logs().w(
        '[media] compress: image encoder returned '
        '${result == null ? 'nothing' : '${result.bytes.length} bytes'}',
      );
      return result != null && result.bytes.length <= maxBytes ? result : null;
    }
    Logs().w('[media] compress: ${file.runtimeType} is not a video or image');
  } catch (e, s) {
    Logs().w('[media] compress: failed', e, s);
  }
  return null;
}

Future<MatrixFile?> _compressVideoToFit(
  MediaCompressor compressor,
  MatrixVideoFile file,
  int maxBytes,
  String? sourcePath,
  void Function()? onStart,
  void Function(double progress)? onProgress,
) async {
  if (!await compressor.supportsVideo()) {
    Logs().w('[media] compress: no video compression on this platform');
    return null;
  }
  var durationMs = file.duration;
  var width = file.width;
  var height = file.height;
  if (durationMs == null || width == null || height == null) {
    final probe = await compressor.probeVideo(file, sourcePath);
    durationMs ??= probe?.durationMs;
    width ??= probe?.width;
    height ??= probe?.height;
  }
  Logs().w(
    '[media] compress: video ${width}x$height, ${durationMs}ms '
    '(from the file: ${file.duration != null})',
  );
  if (durationMs == null || width == null || height == null) {
    Logs().w('[media] compress: no duration or frame size, cannot plan');
    return null;
  }

  var plan = planVideoCompression(
    maxBytes: maxBytes,
    durationMs: durationMs,
    width: width,
    height: height,
  );
  if (plan == null) {
    Logs().w(
      '[media] compress: no plan fits $maxBytes bytes for ${durationMs}ms '
      '(budget below $minimumVideoBitrate bps)',
    );
    return null;
  }
  Logs().w('[media] compress: plan $plan');

  onStart?.call();
  var floor = 0.0;
  for (var pass = 0; pass < 2; pass++) {
    // The first pass takes 80 percent of the bar, the retry the rest.
    final from = floor;
    final span = pass == 0 ? 0.8 : 0.2;
    final result = await compressor.compressVideo(
      VideoCompressionRequest(
        file: file,
        sourcePath: sourcePath,
        plan: plan!,
        durationMs: durationMs,
        onProgress: (p) => onProgress?.call(from + span * p.clamp(0.0, 1.0)),
      ),
    );
    Logs().w(
      '[media] compress: pass ${pass + 1} gave '
      '${result == null ? 'nothing' : '${result.bytes.length} bytes'}',
    );
    if (result == null) return null;
    if (result.bytes.length <= maxBytes) {
      onProgress?.call(1);
      return result;
    }
    floor = 0.8;
    plan = planVideoRetry(
      plan,
      resultBytes: result.bytes.length,
      maxBytes: maxBytes,
      durationMs: durationMs,
      sourceWidth: width,
      sourceHeight: height,
    );
    if (plan == null) {
      Logs().w('[media] compress: no retry plan, still over the limit');
      return null;
    }
    Logs().w('[media] compress: retry plan $plan');
  }
  Logs().w('[media] compress: still over the limit after the retry');
  return null;
}
