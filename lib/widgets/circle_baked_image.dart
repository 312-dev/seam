// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';
import 'dart:isolate';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

/// A picture cut into a circle ahead of drawing, with an anti-aliased edge.
///
/// The GPU cannot give a clipped circle a smooth edge on Android: Impeller
/// draws clips with 4x multisampling, so every pixel on the edge is 0, 25,
/// 50, 75 or 100 % covered, and its signed distance field rendering (off on
/// Android, and never used for clips) would not help. This provider decodes
/// [bytes] to fill a [pixelSize] square, lays the picture over [backdrop]
/// (what shows through a picture with transparent parts), and multiplies
/// every pixel by the share of it inside the circle, measured with 16 x 16
/// samples. The result is drawn as a plain image, one image pixel to one
/// screen pixel, so its edge is as smooth as the samples. Cutting a 72 dp
/// avatar took up to 2.5 ms on a Pixel 10 Pro, more than a frame can spare,
/// so it runs on an isolate of its own (see [_CutWorker]).
///
/// Only the cut picture goes into the [ImageCache]: the decoded one is let
/// go as soon as it is cut, so a cut avatar costs what an uncut one did.
///
/// A picture with more than one frame (an animated GIF or WebP) is not cut:
/// loading it fails with [CircleBakeAnimatedSource], for the caller to draw
/// it clipped instead.
@immutable
class CircleBakedImage extends ImageProvider<CircleBakedImage> {
  final Uint8List bytes;

  /// The width and height of the result, in physical pixels.
  final int pixelSize;
  final Color backdrop;

  const CircleBakedImage(
    this.bytes, {
    required this.pixelSize,
    required this.backdrop,
  });

  /// How long the last cuts held up the UI isolate, in microseconds: the
  /// time to hand the decoded pixels to the isolate that cuts them. The
  /// cutting itself, the decoding and the upload run on other threads.
  @visibleForTesting
  static final List<int> debugBakeMicros = [];

  @override
  Future<CircleBakedImage> obtainKey(ImageConfiguration configuration) =>
      SynchronousFuture<CircleBakedImage>(this);

  @override
  ImageStreamCompleter loadImage(
    CircleBakedImage key,
    ImageDecoderCallback decode,
  ) => OneFrameImageStreamCompleter(
    key._bake(decode),
    informationCollector: () => [
      DiagnosticsProperty<ImageProvider>('Image provider', this),
    ],
  );

  Future<ImageInfo> _bake(ImageDecoderCallback decode) async {
    final buffer = await ui.ImmutableBuffer.fromUint8List(bytes);
    final codec = await decode(buffer, getTargetSize: _coverSize);
    try {
      if (codec.frameCount > 1) throw const CircleBakeAnimatedSource();
      final frame = await codec.getNextFrame();
      final source = frame.image;
      final width = source.width;
      final height = source.height;
      final ByteData? data;
      try {
        data = await source.toByteData(format: ui.ImageByteFormat.rawRgba);
      } finally {
        source.dispose();
      }
      if (data == null) throw StateError('No pixels in the decoded picture');
      final rgba = await _CutWorker.cut(
        data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes),
        width,
        height,
        pixelSize,
        backdrop,
      );
      final done = Completer<ui.Image>();
      ui.decodeImageFromPixels(
        rgba,
        pixelSize,
        pixelSize,
        ui.PixelFormat.rgba8888,
        done.complete,
      );
      return ImageInfo(image: await done.future);
    } finally {
      codec.dispose();
    }
  }

  /// The smallest decoded size that covers a [pixelSize] square, keeping
  /// the picture's aspect ratio.
  ui.TargetImageSize _coverSize(int width, int height) {
    if (width <= 0 || height <= 0) return const ui.TargetImageSize();
    final scale = math.max(pixelSize / width, pixelSize / height);
    return ui.TargetImageSize(
      width: math.max(pixelSize, (width * scale).ceil()),
      height: math.max(pixelSize, (height * scale).ceil()),
    );
  }

  @override
  bool operator ==(Object other) =>
      other is CircleBakedImage &&
      identical(other.bytes, bytes) &&
      other.pixelSize == pixelSize &&
      other.backdrop == backdrop;

  @override
  int get hashCode => Object.hash(identityHashCode(bytes), pixelSize, backdrop);

  @override
  String toString() =>
      'CircleBakedImage(${describeIdentity(bytes)}, $pixelSize px)';
}

/// Thrown by [CircleBakedImage] for a picture with more than one frame.
class CircleBakeAnimatedSource implements Exception {
  const CircleBakeAnimatedSource();
}

/// Cuts pictures with [cutCircle] on one isolate, started on first use and
/// kept: starting an isolate for each picture held the UI isolate up for
/// up to 7 ms when 30 new avatars came on screen at once. The pixels go
/// both ways as [TransferableTypedData], which the message hands over
/// without copying them again. On the web, which has no isolates, the cut
/// runs where it is asked for.
class _CutWorker {
  static _CutWorker? _instance;

  final _pending = <int, Completer<Uint8List>>{};
  final _receive = RawReceivePort(null, 'CircleBakedImage');
  late final Future<SendPort> _send;
  var _next = 0;

  _CutWorker._() {
    final send = Completer<SendPort>();
    _send = send.future;
    _receive.handler = (Object? message) {
      if (message is SendPort) {
        send.complete(message);
        return;
      }
      final (int id, Object result) = message! as (int, Object);
      final done = _pending.remove(id);
      if (done == null) return;
      if (result is TransferableTypedData) {
        done.complete(result.materialize().asUint8List());
      } else {
        done.completeError(StateError('Cutting the picture failed: $result'));
      }
    };
    Isolate.spawn(
      _main,
      _receive.sendPort,
      debugName: 'CircleBakedImage',
      errorsAreFatal: false,
    ).catchError((Object error) {
      if (!send.isCompleted) send.completeError(error);
      return Isolate.current;
    });
  }

  static Future<Uint8List> cut(
    Uint8List source,
    int width,
    int height,
    int pixelSize,
    Color backdrop,
  ) async {
    if (kIsWeb) {
      return cutCircle(
        source,
        sourceWidth: width,
        sourceHeight: height,
        pixelSize: pixelSize,
        backdrop: backdrop,
      );
    }
    final watch = Stopwatch()..start();
    // In the root zone: the worker outlives the zone of whatever first
    // asked for a cut, such as a test's, whose callbacks stop running.
    final worker = _instance ??= Zone.root.run<_CutWorker>(_CutWorker._);
    final id = worker._next++;
    final done = worker._pending[id] = Completer<Uint8List>();
    watch.stop();
    final send = await worker._send;
    watch.start();
    send.send((
      id,
      TransferableTypedData.fromList([source]),
      width,
      height,
      pixelSize,
      backdrop.toARGB32(),
    ));
    watch.stop();
    if (kDebugMode || kProfileMode) {
      final micros = CircleBakedImage.debugBakeMicros
        ..add(watch.elapsedMicroseconds);
      if (micros.length > 200) micros.removeAt(0);
    }
    return done.future;
  }

  static void _main(SendPort replies) {
    final requests = RawReceivePort();
    requests.handler = (Object? message) {
      final (
        int id,
        TransferableTypedData source,
        int width,
        int height,
        int pixelSize,
        int backdrop,
      ) = message! as (int, TransferableTypedData, int, int, int, int);
      try {
        final out = cutCircle(
          source.materialize().asUint8List(),
          sourceWidth: width,
          sourceHeight: height,
          pixelSize: pixelSize,
          backdrop: Color(backdrop),
        );
        replies.send((id, TransferableTypedData.fromList([out])));
      } catch (error) {
        replies.send((id, '$error'));
      }
    };
    replies.send(requests.sendPort);
  }
}

/// The middle [pixelSize] square of a premultiplied RGBA picture
/// ([sourceWidth] by [sourceHeight], at least [pixelSize] each way), laid
/// over [backdrop] and cut into the circle that fills the square, as
/// premultiplied RGBA.
@visibleForTesting
Uint8List cutCircle(
  Uint8List source, {
  required int sourceWidth,
  required int sourceHeight,
  required int pixelSize,
  required Color backdrop,
}) {
  final n = pixelSize;
  final left = (sourceWidth - n) ~/ 2;
  final top = (sourceHeight - n) ~/ 2;
  final br = (backdrop.r * 255).round();
  final bg = (backdrop.g * 255).round();
  final bb = (backdrop.b * 255).round();
  final out = Uint8List(n * n * 4);
  final r = n / 2;
  final r2 = r * r;
  // Pixels whose centre lies further than this from the edge are wholly
  // inside or outside it: a pixel reaches at most sqrt(2) / 2 from its centre.
  const reach = 0.75;
  for (var y = 0; y < n; y++) {
    final dy = y + 0.5 - r;
    final rowIn = ((top + y) * sourceWidth + left) * 4;
    final rowOut = y * n * 4;
    for (var x = 0; x < n; x++) {
      final dx = x + 0.5 - r;
      final d = math.sqrt(dx * dx + dy * dy);
      if (d > r + reach) continue;
      final i = rowIn + x * 4;
      final a = source[i + 3];
      // The picture over the opaque backdrop: opaque everywhere.
      final cr = source[i] + br * (255 - a) ~/ 255;
      final cg = source[i + 1] + bg * (255 - a) ~/ 255;
      final cb = source[i + 2] + bb * (255 - a) ~/ 255;
      final o = rowOut + x * 4;
      if (d < r - reach) {
        out[o] = cr;
        out[o + 1] = cg;
        out[o + 2] = cb;
        out[o + 3] = 255;
        continue;
      }
      var inside = 0;
      for (var sy = 0; sy < 16; sy++) {
        final py = y + (sy + 0.5) / 16 - r;
        for (var sx = 0; sx < 16; sx++) {
          final px = x + (sx + 0.5) / 16 - r;
          if (px * px + py * py <= r2) inside++;
        }
      }
      out[o] = cr * inside ~/ 256;
      out[o + 1] = cg * inside ~/ 256;
      out[o + 2] = cb * inside ~/ 256;
      out[o + 3] = 255 * inside ~/ 256;
    }
  }
  return out;
}

/// [bytes] drawn as a [CircleBakedImage] in a [size] square, cut for the
/// device pixel ratio it is shown at.
///
/// When that ratio changes (a desktop window zoomed, or moved to another
/// screen) the picture is cut again for the new size. Until the new cut is
/// ready the old one stays up, scaled, and once it is shown the old one is
/// taken out of the [ImageCache], so zooming back and forth keeps one cut
/// per avatar, two while a new one is on its way.
///
/// Until the first cut is ready nothing is drawn, as for any picture still
/// being decoded; it is never shown uncut.
class CircleBakedPicture extends StatefulWidget {
  final Uint8List bytes;
  final double size;
  final Color backdrop;
  final Animation<double>? opacity;
  final ImageFrameBuilder? frameBuilder;

  /// Shown instead when the picture cannot be cut: it does not decode, or
  /// it is animated ([CircleBakeAnimatedSource]).
  final ImageErrorWidgetBuilder? errorBuilder;

  const CircleBakedPicture({
    required this.bytes,
    required this.size,
    required this.backdrop,
    this.opacity,
    this.frameBuilder,
    this.errorBuilder,
    super.key,
  });

  /// The physical size [size] logical pixels take at [devicePixelRatio].
  static int pixelSizeFor(double size, double devicePixelRatio) =>
      math.max(1, (size * devicePixelRatio).round());

  @override
  State<CircleBakedPicture> createState() => _CircleBakedPictureState();
}

class _CircleBakedPictureState extends State<CircleBakedPicture> {
  CircleBakedImage? _shown;
  CircleBakedImage? _pending;
  ImageStream? _pendingStream;
  ImageStreamListener? _pendingListener;

  @override
  void dispose() {
    _stopWaiting();
    super.dispose();
  }

  void _stopWaiting() {
    final listener = _pendingListener;
    if (listener != null) _pendingStream?.removeListener(listener);
    _pendingStream = null;
    _pendingListener = null;
    _pending = null;
  }

  /// Keeps [_shown] up until [next] has its picture, then lets the old cut
  /// go.
  void _switchTo(CircleBakedImage next) {
    if (next == _shown || next == _pending) return;
    _stopWaiting();
    final previous = _shown;
    if (previous == null) {
      _shown = next;
      return;
    }
    _pending = next;
    final stream = next.resolve(createLocalImageConfiguration(context));
    late final ImageStreamListener listener;
    listener = ImageStreamListener(
      (image, synchronous) {
        image.dispose();
        void swap() {
          if (!mounted || _pending != next) return;
          _stopWaiting();
          _shown = next;
          PaintingBinding.instance.imageCache.evict(previous);
        }

        if (synchronous) {
          swap();
        } else {
          setState(swap);
        }
      },
      onError: (error, stack) {
        // Shown, and reported, by the Image below. An error already known
        // arrives while this builds, when it cannot be rebuilt.
        scheduleMicrotask(() {
          if (!mounted || _pending != next) return;
          setState(() {
            _stopWaiting();
            _shown = next;
            PaintingBinding.instance.imageCache.evict(previous);
          });
        });
      },
    );
    _pendingStream = stream;
    _pendingListener = listener;
    stream.addListener(listener);
  }

  @override
  Widget build(BuildContext context) {
    final pixelSize = CircleBakedPicture.pixelSizeFor(
      widget.size,
      MediaQuery.devicePixelRatioOf(context),
    );
    _switchTo(
      CircleBakedImage(
        widget.bytes,
        pixelSize: pixelSize,
        backdrop: widget.backdrop,
      ),
    );
    return Image(
      image: _shown!,
      width: widget.size,
      height: widget.size,
      fit: BoxFit.fill,
      opacity: widget.opacity,
      filterQuality: FilterQuality.low,
      gaplessPlayback: true,
      frameBuilder: widget.frameBuilder,
      errorBuilder: widget.errorBuilder,
    );
  }
}
