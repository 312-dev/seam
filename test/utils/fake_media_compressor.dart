// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:typed_data';

import 'package:fluffychat/utils/media_compression.dart';
import 'package:matrix/matrix.dart';

/// A [MediaCompressor] for tests: it records what it was asked and answers
/// each video pass with the next size in [videoSizes] (the last one repeats),
/// each image with [imageSize].
class FakeMediaCompressor extends MediaCompressor {
  FakeMediaCompressor({
    this.videoSizes = const [10],
    this.imageSize = 10,
    this.supportsVideoCompression = true,
    this.supportsImageCompression = true,
    this.fails = false,
    this.sourceFps,
  });

  final List<int> videoSizes;
  final int imageSize;
  final bool supportsVideoCompression;
  final bool supportsImageCompression;

  /// Whether every compression returns null, as a failed encode does.
  final bool fails;

  /// The frame rate every probe reports; none when null.
  final double? sourceFps;

  final videoRequests = <VideoCompressionRequest>[];
  final imageRequests = <ImageCompressionRequest>[];

  @override
  Future<bool> supportsVideo() async => supportsVideoCompression;

  @override
  Future<bool> supportsImage() async => supportsImageCompression;

  @override
  Future<double?> probeFrameRate(MatrixFile file, String? sourcePath) async =>
      sourceFps;

  @override
  Future<VideoProbe?> probeVideo(MatrixFile file, String? sourcePath) async =>
      (durationMs: 20000, width: 1920, height: 1080);

  @override
  Future<MatrixVideoFile?> compressVideo(
    VideoCompressionRequest request,
  ) async {
    videoRequests.add(request);
    request.onProgress(0.5);
    request.onProgress(1);
    if (fails) return null;
    final size =
        videoSizes[(videoRequests.length - 1).clamp(0, videoSizes.length - 1)];
    return MatrixVideoFile(
      bytes: Uint8List(size),
      name: 'small.mp4',
      mimeType: 'video/mp4',
      width: request.plan.width,
      height: request.plan.height,
      duration: request.durationMs,
    );
  }

  @override
  Future<MatrixImageFile?> compressImage(
    ImageCompressionRequest request,
  ) async {
    imageRequests.add(request);
    request.onProgress(1);
    if (fails) return null;
    return MatrixImageFile(
      bytes: Uint8List(imageSize),
      name: 'small.jpg',
      mimeType: 'image/jpeg',
    );
  }
}
