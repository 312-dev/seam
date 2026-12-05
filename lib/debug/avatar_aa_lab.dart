// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

// Experiment, not for merge (branch exp/avatar-aa): a screen that draws the
// same avatars several ways so their edges can be screenshotted and compared
// on a device, and a scroll benchmark for each way.
//
// Only a build made with `--dart-define=SEAM_AVATAR_AA_LAB=true` that is not
// a release build shows it (see main.dart); MainActivity passes the launch
// extras over the `seam/aa_lab` channel:
//   aa_mode     "static" (default) or "bench"
//   aa_variant  for "bench": V0, V0c, V1, V2, V2b, V3 or V5
//   aa_sdf      true: the engine was started with --impeller-use-sdfs

import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:fluffychat/config/themes.dart';
import 'package:fluffychat/utils/string_color.dart';
import 'package:fluffychat/widgets/avatar.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

const bool kAvatarAaLab = bool.fromEnvironment('SEAM_AVATAR_AA_LAB');

const _channel = MethodChannel('seam/aa_lab');

/// The ring colour of the generated photo: every pixel of the photo further
/// than [_photoPlainFrom] of its half width from the centre has this colour,
/// so an edge pixel's blend between it and the page can be measured.
const _photoRing = Color(0xFF2F6DB5);
const _photoPlainFrom = 0.55;

const _variants = ['V0', 'V0c', 'V1', 'V2', 'V2b', 'V3', 'V5'];
const _sizes = [72.0, 48.0, 32.0];
const _letterName = 'Grayson Adams';

Future<void> runAvatarAaLab() async {
  WidgetsFlutterBinding.ensureInitialized();
  var args = const <Object?, Object?>{};
  try {
    args = await _channel.invokeMapMethod<Object?, Object?>('args') ?? const {};
  } on MissingPluginException {
    // Not Android: the static page with no SDF note.
  }
  final photo = await _makePhoto();
  runApp(
    _LabApp(
      mode: args['mode'] as String? ?? 'static',
      variant: args['variant'] as String? ?? 'V0',
      sdf: args['sdf'] == true,
      photo: photo,
    ),
  );
}

/// A 512 px square "photo": a textured middle and a plain ring of
/// [_photoRing] towards the edge.
Future<Uint8List> _makePhoto() async {
  const s = 512.0;
  final recorder = ui.PictureRecorder();
  final canvas = Canvas(recorder);
  canvas.drawRect(const Rect.fromLTWH(0, 0, s, s), Paint()..color = _photoRing);
  const c = Offset(s / 2, s / 2);
  canvas.drawCircle(
    c,
    s / 2 * (_photoPlainFrom - 0.05),
    Paint()
      ..shader = ui.Gradient.radial(c, s / 2 * _photoPlainFrom, const [
        Color(0xFFF4C99B),
        Color(0xFF8A4B2A),
        _photoRing,
      ], const [0.0, 0.7, 1.0]),
  );
  for (var i = 0; i < 12; i++) {
    final a = i * math.pi / 6;
    canvas.drawLine(
      c,
      c + Offset(math.cos(a), math.sin(a)) * s * 0.2,
      Paint()
        ..color = const Color(0xFF1B1B1B)
        ..strokeWidth = 3,
    );
  }
  final image = await recorder.endRecording().toImage(s.toInt(), s.toInt());
  final png = await image.toByteData(format: ui.ImageByteFormat.png);
  image.dispose();
  return png!.buffer.asUint8List();
}

class _LabApp extends StatelessWidget {
  final String mode;
  final String variant;
  final bool sdf;
  final Uint8List photo;

  const _LabApp({
    required this.mode,
    required this.variant,
    required this.sdf,
    required this.photo,
  });

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: FluffyThemes.buildTheme(context, Brightness.light),
      home: mode == 'bench'
          ? _Bench(variant: variant, sdf: sdf, photo: photo)
          : _StaticPage(sdf: sdf, photo: photo),
    );
  }
}

/// Decoded copies of the photo at a device pixel size, shared by the
/// variants that draw a `ui.Image` themselves.
final _decoded = <int, Future<ui.Image>>{};

Future<ui.Image> _decode(Uint8List bytes, int px) => _decoded[px] ??= () async {
  final codec = await ui.instantiateImageCodec(
    bytes,
    targetWidth: px,
    targetHeight: px,
  );
  return (await codec.getNextFrame()).image;
}();

/// One avatar drawn the way [variant] names.
class _VariantAvatar extends StatelessWidget {
  final String variant;
  final double size;
  final Uint8List? photo;
  final String name;

  const _VariantAvatar({
    required this.variant,
    required this.size,
    required this.photo,
    this.name = _letterName,
  });

  @override
  Widget build(BuildContext context) {
    final dpr = MediaQuery.devicePixelRatioOf(context);
    final colors = Avatar.calcFallbackLetters(name).avatarColors;
    final letters = Text(
      Avatar.calcFallbackLetters(name),
      textAlign: TextAlign.center,
      style: TextStyle(
        color: colors.onFill,
        fontWeight: FontWeight.bold,
        fontSize: (size / 2.5).roundToDouble(),
      ),
    );
    final photo = this.photo;
    switch (variant) {
      case 'V0':
        return Avatar(name: name, photo: photo, size: size);
      case 'V0c':
        return Avatar(
          name: name,
          photo: photo,
          size: size,
          shapeBorder: const CircleBorder(),
        );
      case 'V1':
        return SizedBox.square(
          dimension: size,
          child: DecoratedBox(
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: photo == null ? colors.fill : null,
              image: photo == null
                  ? null
                  : DecorationImage(
                      image: ResizeImage(
                        MemoryImage(photo),
                        width: (size * dpr).round(),
                        height: (size * dpr).round(),
                      ),
                      fit: BoxFit.cover,
                    ),
            ),
            child: photo == null ? Center(child: letters) : null,
          ),
        );
      case 'V2':
      case 'V2b':
        if (photo == null) {
          return SizedBox.square(
            dimension: size,
            child: CustomPaint(
              painter: _CirclePainter(color: colors.fill),
              child: Center(child: letters),
            ),
          );
        }
        return _ImageBuilder(
          future: _decode(photo, (size * dpr).round()),
          size: size,
          builder: (image) => CustomPaint(
            size: Size.square(size),
            painter: variant == 'V2'
                ? _CirclePainter(image: image)
                : _MaskedImagePainter(image),
          ),
        );
      case 'V3':
        final px = (size * dpr).round();
        return _ImageBuilder(
          future: photo == null
              ? _bakeDisc(colors.fill, px)
              : _bakePhoto(photo, px),
          size: size,
          builder: (image) => Stack(
            alignment: Alignment.center,
            children: [
              RawImage(
                image: image,
                width: size,
                height: size,
                filterQuality: FilterQuality.none,
              ),
              if (photo == null) letters,
            ],
          ),
        );
    }
      case 'V5':
        // The avatar's own content, unclipped, under a circular mask layer.
        // The photo sits behind a RepaintBoundary and fades in, as MxcImage's
        // does, so the mask has to compose with a child that has layers.
        return SizedBox.square(
          dimension: size,
          child: _RampMask(
            size: size,
            child: photo == null
                ? ColoredBox(
                    color: colors.fill,
                    child: Center(child: letters),
                  )
                : ColoredBox(
                    color: Colors.white,
                    child: RepaintBoundary(
                      child: Image(
                        image: ResizeImage(
                          MemoryImage(photo),
                          width: (size * dpr).round(),
                          height: (size * dpr).round(),
                        ),
                        width: size,
                        height: size,
                        fit: BoxFit.cover,
                        frameBuilder: (context, child, frame, sync) =>
                            AnimatedOpacity(
                              opacity: frame == null && !sync ? 0 : 1,
                              duration: const Duration(milliseconds: 250),
                              child: child,
                            ),
                      ),
                    ),
                  ),
          ),
        );
    }
    throw ArgumentError(variant);
  }
}

/// V5: [child] kept only inside the circle, through a [ShaderMask] whose
/// radial gradient falls from opaque to transparent across one device pixel
/// at the radius ([BlendMode.dstIn]). A mask layer, so it works over a child
/// that has layers of its own, unlike a clip-free saveLayer in a painter.
class _RampMask extends StatelessWidget {
  final double size;
  final Widget child;

  const _RampMask({required this.size, required this.child});

  @override
  Widget build(BuildContext context) {
    final px = 1 / MediaQuery.devicePixelRatioOf(context);
    final r = size / 2;
    return ShaderMask(
      blendMode: BlendMode.dstIn,
      shaderCallback: (rect) => ui.Gradient.radial(
        rect.center,
        r + px / 2,
        const [Color(0xFFFFFFFF), Color(0xFFFFFFFF), Color(0x00FFFFFF)],
        [0, (r - px / 2) / (r + px / 2), 1],
      ),
      child: child,
    );
  }
}

class _ImageBuilder extends StatelessWidget {
  final Future<ui.Image> future;
  final double size;
  final Widget Function(ui.Image) builder;

  const _ImageBuilder({
    required this.future,
    required this.size,
    required this.builder,
  });

  @override
  Widget build(BuildContext context) => SizedBox.square(
    dimension: size,
    child: FutureBuilder<ui.Image>(
      future: future,
      builder: (context, snap) =>
          snap.hasData ? builder(snap.data!) : const SizedBox.shrink(),
    ),
  );
}

/// V2: one `drawCircle`, with a solid colour or the photo as an image shader.
class _CirclePainter extends CustomPainter {
  final Color? color;
  final ui.Image? image;

  const _CirclePainter({this.color, this.image});

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()..isAntiAlias = true;
    final image = this.image;
    if (image != null) {
      final scale = size.width / image.width;
      paint
        ..shader = ImageShader(
          image,
          TileMode.clamp,
          TileMode.clamp,
          Matrix4.diagonal3Values(scale, scale, 1).storage,
        )
        ..filterQuality = FilterQuality.medium;
    } else {
      paint.color = color!;
    }
    canvas.drawCircle(size.center(Offset.zero), size.width / 2, paint);
  }

  @override
  bool shouldRepaint(_CirclePainter old) =>
      old.color != color || old.image != image;
}

/// V2b: a solid circle in a layer, then the photo drawn into the layer with
/// [BlendMode.srcIn], so the photo takes the circle's coverage as its alpha.
class _MaskedImagePainter extends CustomPainter {
  final ui.Image image;

  const _MaskedImagePainter(this.image);

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    canvas.saveLayer(rect, Paint());
    canvas.drawCircle(
      rect.center,
      size.width / 2,
      Paint()..color = const Color(0xFFFFFFFF),
    );
    canvas.drawImageRect(
      image,
      Rect.fromLTWH(0, 0, image.width.toDouble(), image.height.toDouble()),
      rect,
      Paint()
        ..blendMode = BlendMode.srcIn
        ..filterQuality = FilterQuality.medium,
    );
    canvas.restore();
  }

  @override
  bool shouldRepaint(_MaskedImagePainter old) => old.image != image;
}

/// The share of a pixel inside the circle of radius px/2 centred in a px
/// square, from 16 x 16 samples. Pixels clearly inside or outside skip the
/// sampling.
Float32List _coverage(int px) {
  final out = Float32List(px * px);
  final r = px / 2;
  for (var y = 0; y < px; y++) {
    for (var x = 0; x < px; x++) {
      final dx = x + 0.5 - r, dy = y + 0.5 - r;
      final d = math.sqrt(dx * dx + dy * dy);
      double cov;
      if (d < r - 0.75) {
        cov = 1;
      } else if (d > r + 0.75) {
        cov = 0;
      } else {
        var n = 0;
        for (var sy = 0; sy < 16; sy++) {
          final py = y + (sy + 0.5) / 16 - r;
          for (var sx = 0; sx < 16; sx++) {
            final pxs = x + (sx + 0.5) / 16 - r;
            if (pxs * pxs + py * py <= r * r) n++;
          }
        }
        cov = n / 256;
      }
      out[y * px + x] = cov;
    }
  }
  return out;
}

final _bakes = <String, Future<ui.Image>>{};

/// Milliseconds each bake took on the UI isolate, for the report.
final bakeMillis = <String, int>{};

/// V3: [rgba] (premultiplied, px square) with every channel scaled by the
/// circle's coverage, as an image drawn 1:1 on the device pixels.
Future<ui.Image> _applyMask(String key, Uint8List rgba, int px) {
  final sw = Stopwatch()..start();
  final cov = _coverage(px);
  for (var i = 0; i < px * px; i++) {
    final c = cov[i];
    if (c == 1) continue;
    for (var k = 0; k < 4; k++) {
      rgba[i * 4 + k] = (rgba[i * 4 + k] * c).round();
    }
  }
  bakeMillis[key] = sw.elapsedMilliseconds;
  final done = Completer<ui.Image>();
  ui.decodeImageFromPixels(rgba, px, px, ui.PixelFormat.rgba8888, done.complete);
  return done.future;
}

Future<ui.Image> _bakeDisc(Color color, int px) =>
    _bakes['disc-${color.toARGB32()}-$px'] ??= () {
      final rgba = Uint8List(px * px * 4);
      final c = [
        (color.r * 255).round(),
        (color.g * 255).round(),
        (color.b * 255).round(),
        255,
      ];
      for (var i = 0; i < px * px; i++) {
        rgba.setRange(i * 4, i * 4 + 4, c);
      }
      return _applyMask('disc-$px', rgba, px);
    }();

Future<ui.Image> _bakePhoto(Uint8List bytes, int px) =>
    _bakes['photo-$px'] ??= () async {
      final image = await _decode(bytes, px);
      final data = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
      return _applyMask(
        'photo-$px',
        Uint8List.fromList(data!.buffer.asUint8List()),
        px,
      );
    }();

/// Every variant in a grid: per row the letter avatar then the photo, at
/// each of [_sizes]. Cells sit on multiples of 8 logical pixels so a whole
/// number of device pixels apart at the usual ratios.
class _StaticPage extends StatefulWidget {
  final bool sdf;
  final Uint8List photo;

  const _StaticPage({required this.sdf, required this.photo});

  @override
  State<_StaticPage> createState() => _StaticPageState();
}

class _StaticPageState extends State<_StaticPage> {
  static const _top = 64.0;
  static const _left = 56.0;
  static const _rowHeight = 88.0;
  final _keys = <String, GlobalKey>{};

  @override
  void initState() {
    super.initState();
    // After the images have had time to decode and bake.
    Timer(const Duration(seconds: 3), _report);
  }

  /// Logs each cell's rectangle in device pixels, for the measurement.
  void _report() {
    final dpr = MediaQuery.devicePixelRatioOf(context);
    final cells = <String, List<double>>{};
    _keys.forEach((id, key) {
      final box = key.currentContext?.findRenderObject() as RenderBox?;
      if (box == null) return;
      final o = box.localToGlobal(Offset.zero);
      cells[id] = [o.dx * dpr, o.dy * dpr, box.size.width * dpr];
    });
    debugPrint(
      'AA_CELLS ${jsonEncode({'dpr': dpr, 'sdf': widget.sdf, 'bakeMs': bakeMillis, 'cells': cells})}',
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final children = <Widget>[
      Positioned(
        left: 8,
        top: 24,
        child: Text(
          'Avatar AA lab, SDF arg ${widget.sdf ? 'ON' : 'off'}',
          style: theme.textTheme.labelMedium,
        ),
      ),
    ];
    for (var row = 0; row < _variants.length; row++) {
      final v = _variants[row];
      final top = _top + row * _rowHeight;
      children.add(
        Positioned(
          left: 8,
          top: top,
          child: Text(v, style: theme.textTheme.labelLarge),
        ),
      );
      var x = _left;
      for (final isPhoto in [false, true]) {
        for (final size in _sizes) {
          final id = '$v-${isPhoto ? 'photo' : 'letter'}-${size.toInt()}';
          final key = _keys[id] ??= GlobalKey();
          children.add(
            Positioned(
              left: x,
              top: top,
              child: KeyedSubtree(
                key: key,
                child: _VariantAvatar(
                  variant: v,
                  size: size,
                  photo: isPhoto ? widget.photo : null,
                ),
              ),
            ),
          );
          x += size + 8;
        }
      }
    }
    return Scaffold(
      backgroundColor: theme.colorScheme.surface,
      body: Stack(children: children),
    );
  }
}

/// A chat-list-like column of 48 dp avatars in one variant, scrolled from
/// top to bottom at a steady speed; logs frame build and raster times.
class _Bench extends StatefulWidget {
  final String variant;
  final bool sdf;
  final Uint8List photo;

  const _Bench({required this.variant, required this.sdf, required this.photo});

  @override
  State<_Bench> createState() => _BenchState();
}

class _BenchState extends State<_Bench> {
  final _controller = ScrollController();
  final _timings = <ui.FrameTiming>[];
  String _result = 'warming up';

  static const _names = [
    'Grayson Adams', 'Alex Kim', 'Morgan Lee', 'Sam Ortiz', 'Jamie Fox',
    'Riley Chen', 'Taylor Brooks', 'Casey Nguyen', 'Jordan Patel',
    'Avery Stone', 'Quinn Diaz', 'Drew Walsh',
  ];

  @override
  void initState() {
    super.initState();
    unawaited(_run());
  }

  void _collect(List<ui.FrameTiming> t) => _timings.addAll(t);

  Future<void> _run() async {
    await Future<void>.delayed(const Duration(seconds: 3));
    // One warm-up pass down and back, so decoding and baking are not timed.
    await _controller.animateTo(
      _controller.position.maxScrollExtent,
      duration: const Duration(seconds: 4),
      curve: Curves.linear,
    );
    _controller.jumpTo(0);
    await Future<void>.delayed(const Duration(seconds: 1));
    SchedulerBinding.instance.addTimingsCallback(_collect);
    for (var pass = 0; pass < 2; pass++) {
      await _controller.animateTo(
        _controller.position.maxScrollExtent,
        duration: const Duration(seconds: 8),
        curve: Curves.linear,
      );
      await _controller.animateTo(
        0,
        duration: const Duration(seconds: 8),
        curve: Curves.linear,
      );
    }
    await Future<void>.delayed(const Duration(milliseconds: 500));
    SchedulerBinding.instance.removeTimingsCallback(_collect);
    double pct(List<double> xs, double p) =>
        xs[((xs.length - 1) * p).round()];
    List<double> ms(Duration Function(ui.FrameTiming) f) =>
        _timings.map((t) => f(t).inMicroseconds / 1000).toList()..sort();
    final build = ms((t) => t.buildDuration);
    final raster = ms((t) => t.rasterDuration);
    final total = ms((t) => t.totalSpan);
    final budget =
        1000 / (WidgetsBinding.instance.platformDispatcher.displays.first.refreshRate);
    final jank = _timings
        .where(
          (t) =>
              t.buildDuration.inMicroseconds / 1000 > budget ||
              t.rasterDuration.inMicroseconds / 1000 > budget,
        )
        .length;
    final r = {
      'variant': widget.variant,
      'sdf': widget.sdf,
      'frames': _timings.length,
      'budgetMs': budget,
      'jank': jank,
      'build_p50': pct(build, .5),
      'build_p90': pct(build, .9),
      'build_p99': pct(build, .99),
      'raster_p50': pct(raster, .5),
      'raster_p90': pct(raster, .9),
      'raster_p99': pct(raster, .99),
      'total_p90': pct(total, .9),
      'bakeMs': bakeMillis,
    };
    debugPrint('AA_BENCH ${jsonEncode(r)}');
    if (mounted) setState(() => _result = jsonEncode(r));
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      backgroundColor: theme.colorScheme.surface,
      appBar: AppBar(title: Text('Bench ${widget.variant}')),
      body: Column(
        children: [
          Text(_result, style: theme.textTheme.bodySmall),
          Expanded(
            child: ListView.builder(
              controller: _controller,
              itemCount: 400,
              itemExtent: 72,
              itemBuilder: (context, i) {
                final isPhoto = i % 3 == 0;
                final name = _names[i % _names.length];
                return ListTile(
                  leading: _VariantAvatar(
                    variant: widget.variant,
                    size: 48,
                    photo: isPhoto ? widget.photo : null,
                    name: name,
                  ),
                  title: Text('$name $i'),
                  subtitle: const Text('Last message preview text'),
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}

/// Whether this build should open the lab instead of the app.
bool get avatarAaLabRequested => !kReleaseMode && kAvatarAaLab;
