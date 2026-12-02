// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:math' as math;

import 'package:fluffychat/config/themes.dart';
import 'package:fluffychat/utils/firm_press.dart';
import 'package:material_ui/material_ui.dart';

/// The press effect of a chat list row or pin, which stands in for
/// Material's ink there on touch: a hard-edged circle in the theme's
/// primary colour at [pressedOpacity], clipped to [shape] over the area of [child], with the
/// area tinted under it at [tintShare] of that, both scaled with the
/// circle.
///
/// - A touch going down shows a circle of [touchRadius] at the finger at
///   once.
/// - Lifted as a tap, the circle spreads to the area's far corner over
///   [tapSpread] and fades over [tapFade], as Material's ripple does.
/// - Armed by [gate], it follows the press's [FirmPressGate.progress]: it
///   grows at the pace the pressure sets, reaching the far corner as the
///   peek opens, then completes and fades under the card. While the
///   progress drains, under the release level, it shrinks back towards the
///   finger, and pressing again grows it on from there.
/// - Released from arming (drained, moved away or off the area, lifted, a
///   second finger), it shrinks back to the finger and fades over
///   [releaseDuration]; arming it again grows on from where it is.
/// - Taken by a scroll (one past [FirmPressGate.driftTolerance]; a shorter
///   one keeps it, as the press may still arm) or an ordinary long press,
///   or lifted after a shorter scroll, it fades over [dismissDuration], and
///   that touch shows nothing more.
///
/// A mouse or trackpad shows nothing here; their ink is the area's own.
/// With animations turned off ([MediaQuery.disableAnimationsOf]) nothing
/// grows: an armed touch shows the state layer over the whole area, still,
/// and a tap flashes it for [flashDuration].
///
/// The circle is painted over the area's background and under [child], as
/// Material's own ink is.
class FirmPressCircle extends StatefulWidget {
  /// The circle's opacity: 16% of the accent, brighter than Material 3's
  /// pressed state layer (`md.sys.state.pressed.state-layer-opacity`, 0.1,
  /// https://m3.material.io/foundations/interaction/states/state-layers)
  /// so that it reads on both themes.
  static const double pressedOpacity = 0.16;

  /// How much of [pressedOpacity] the area takes as its tint under a full
  /// circle.
  static const double tintShare = 0.4;

  /// The circle's radius as a finger goes down.
  static const double touchRadius = 18;

  /// How long a tap's circle takes to reach the far corner.
  static const tapSpread = Duration(milliseconds: 225);

  /// How long a tap's circle takes to fade.
  static const tapFade = Duration(milliseconds: 300);

  /// How long the circle takes to shrink and fade once the touch is no
  /// longer armed, or to fade once the peek opens.
  static const releaseDuration = Duration(milliseconds: 150);

  /// How long the circle takes to fade once a scroll or a long press takes
  /// the touch.
  static const dismissDuration = Duration(milliseconds: 100);

  /// How long a tap shows the still tint with animations off.
  static const flashDuration = Duration(milliseconds: 100);

  final FirmPressGate gate;
  final ShapeBorder shape;
  final Widget child;

  const FirmPressCircle({
    required this.gate,
    required this.shape,
    required this.child,
    super.key,
  });

  @override
  State<FirmPressCircle> createState() => FirmPressCircleState();
}

class FirmPressCircleState extends State<FirmPressCircle>
    with TickerProviderStateMixin {
  /// The circle's radius, as a fraction of the distance to the far corner.
  late final AnimationController _size = AnimationController(vsync: this);

  /// The circle's and the tint's opacity, as a fraction of theirs.
  late final AnimationController _fade = AnimationController(vsync: this);

  /// Times the flash of a tap with animations off.
  late final AnimationController _flash =
      AnimationController(vsync: this, duration: FirmPressCircle.flashDuration)
        ..addStatusListener((status) {
          if (status == AnimationStatus.completed && mounted) {
            setState(() => _still = widget.gate.armed);
          }
        });

  /// Where the finger went down, in this widget's coordinates.
  Offset _center = Offset.zero;

  /// The gate's [FirmPressGate.touches] that [_center] is from.
  int _touch = 0;

  /// The circle's size as the finger goes down, as a fraction of the
  /// distance to the far corner.
  double _base = 0;

  /// Where the circle's run under way, while armed, is heading and when it
  /// gets there by the clock of the touch's events.
  ({bool rising, Duration end})? _heading;

  /// Whether the current touch has been armed.
  bool _armedThisTouch = false;

  /// Whether the circle of the current touch has been sent away.
  bool _done = false;

  bool _still = false;

  /// The radius, as a fraction of the distance from the finger to the far
  /// corner, that the circle has now.
  double get progress => _size.value;

  /// The opacity the circle and tint have now, as a fraction of theirs.
  double get opacity => _fade.value;

  /// Where the circle grows from, in this widget's coordinates.
  Offset get center => _center;

  /// Whether the still tint of [MediaQuery.disableAnimationsOf] shows.
  bool get still => _still;

  @override
  void initState() {
    super.initState();
    _touch = widget.gate.touches;
    widget.gate.changes.addListener(_changed);
  }

  @override
  void didUpdateWidget(FirmPressCircle oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.gate != widget.gate) {
      oldWidget.gate.changes.removeListener(_changed);
      widget.gate.changes.addListener(_changed);
      _touch = widget.gate.touches;
    }
  }

  @override
  void dispose() {
    widget.gate.changes.removeListener(_changed);
    _size.dispose();
    _fade.dispose();
    _flash.dispose();
    super.dispose();
  }

  void _animate(
    AnimationController controller,
    double target,
    Duration duration, [
    Curve curve = FluffyThemes.animationCurve,
  ]) => controller.animateTo(target, duration: duration, curve: curve);

  void _changed() {
    if (!mounted) return;
    final gate = widget.gate;
    final still = MediaQuery.disableAnimationsOf(context);
    final box = context.findRenderObject();
    if (gate.touches != _touch) {
      // A new touch: its circle starts small at the finger, at once.
      _touch = gate.touches;
      _heading = null;
      _armedThisTouch = false;
      _done = false;
      _flash.stop();
      if (box is RenderBox && box.hasSize) {
        _center = box.globalToLocal(gate.downPosition);
        final far = FirmPressCirclePainter.farCorner(_center, box.size);
        _base = far <= 0 ? 0 : math.min(1, FirmPressCircle.touchRadius / far);
        _size.value = still ? 0 : _base;
        _fade.value = still ? 0 : 1;
      }
    }
    if (gate.armed) {
      _armedThisTouch = true;
      _done = false;
      if (still) return _setStill(true);
      _animate(_fade, 1, const Duration(milliseconds: 50), Curves.linear);
      // The gate's progress moves at its rate until the next change: the
      // circle heads, from the size it has, for where that pace ends (the
      // far corner as the peek opens, or the finger's size as the progress
      // drains) and gets there when the progress does.
      final rate = gate.rate;
      final progress = gate.progress;
      if (rate == 0) return;
      final left = Duration(
        microseconds:
            ((rate > 0 ? (1 - progress) / rate : progress / -rate) * 1e6)
                .round(),
      );
      // A restart starts counting at the next frame, and the pressure
      // changes with nearly every frame: the run under way is kept unless
      // the end moves by more than the gate's tolerance or turns round.
      final end = gate.progressTime + left;
      final heading = _heading;
      if (_size.isAnimating &&
          heading != null &&
          heading.rising == rate > 0 &&
          (end - heading.end).abs() <= FirmPressGate.rampTolerance) {
        return;
      }
      _heading = (rising: rate > 0, end: end);
      _animate(_size, rate > 0 ? 1 : _base, left, Curves.linear);
      return;
    }
    // What follows sets the circle off elsewhere.
    _heading = null;
    if (still && !_flash.isAnimating) _setStill(false);
    if (gate.firmFired) {
      if (still) return;
      // The growth, timed to end now, is left to finish; a circle that was
      // shrinking fills the area as it fades.
      if (!_size.isAnimating || _size.status != AnimationStatus.forward) {
        _animate(_size, 1, FirmPressCircle.releaseDuration);
      }
      _animate(_fade, 0, FirmPressCircle.releaseDuration);
      return;
    }
    if (_done) return;
    if (_armedThisTouch) {
      // Eased off, moved, lifted or joined by another finger while armed.
      _done = true;
      if (still) return;
      _animate(_size, 0, FirmPressCircle.releaseDuration);
      _animate(_fade, 0, FirmPressCircle.releaseDuration);
      return;
    }
    if (gate.barred || gate.longPressClaimed || gate.cancelled) {
      _done = true;
      _animate(_fade, 0, FirmPressCircle.dismissDuration);
      return;
    }
    if (gate.touching) return;
    _done = true;
    // Lifted after a scroll that stayed short of barring the touch.
    if (gate.moved) {
      _animate(_fade, 0, FirmPressCircle.dismissDuration);
      return;
    }
    // Lifted before arming or a long press, without moving: a tap.
    if (still) {
      _setStill(true);
      _flash.forward(from: 0);
      return;
    }
    _animate(_size, 1, FirmPressCircle.tapSpread, Curves.easeOut);
    _animate(_fade, 0, FirmPressCircle.tapFade, Curves.easeIn);
  }

  void _setStill(bool still) {
    if (still != _still) setState(() => _still = still);
  }

  @override
  Widget build(BuildContext context) {
    final color = Theme.of(context).colorScheme.primary;
    return CustomPaint(
      key: const ValueKey('firm-press-circle'),
      painter: FirmPressCirclePainter(
        state: this,
        shape: widget.shape,
        textDirection: Directionality.maybeOf(context),
        color: color,
        repaint: Listenable.merge([_size, _fade]),
      ),
      child: widget.child,
    );
  }
}

/// Paints a [FirmPressCircleState]: the circle and the tint under it, both
/// clipped to [shape] over the painted area.
class FirmPressCirclePainter extends CustomPainter {
  final FirmPressCircleState state;
  final ShapeBorder shape;
  final TextDirection? textDirection;

  /// The state layer's colour, at full opacity.
  final Color color;

  FirmPressCirclePainter({
    required this.state,
    required this.shape,
    required this.color,
    this.textDirection,
    super.repaint,
  });

  /// The distance from [center] to the furthest corner of [size].
  static double farCorner(Offset center, Size size) => [
    Offset.zero,
    Offset(size.width, 0),
    Offset(0, size.height),
    Offset(size.width, size.height),
  ].map((corner) => (corner - center).distance).reduce(math.max);

  @override
  void paint(Canvas canvas, Size size) {
    const opacity = FirmPressCircle.pressedOpacity;
    final rect = Offset.zero & size;
    if (state.still) {
      canvas.save();
      canvas.clipPath(shape.getOuterPath(rect, textDirection: textDirection));
      canvas.drawRect(rect, Paint()..color = color.withValues(alpha: opacity));
      canvas.restore();
      return;
    }
    final fade = state.opacity;
    final progress = state.progress;
    if (fade <= 0 || progress <= 0) return;
    canvas.save();
    canvas.clipPath(shape.getOuterPath(rect, textDirection: textDirection));
    canvas.drawRect(
      rect,
      Paint()
        ..color = color.withValues(
          alpha: opacity * FirmPressCircle.tintShare * fade * progress,
        ),
    );
    canvas.drawCircle(
      state.center,
      progress * farCorner(state.center, size),
      Paint()..color = color.withValues(alpha: opacity * fade),
    );
    canvas.restore();
  }

  @override
  bool shouldRepaint(FirmPressCirclePainter oldDelegate) =>
      oldDelegate.state != state ||
      oldDelegate.shape != shape ||
      oldDelegate.color != color ||
      oldDelegate.textDirection != textDirection;
}

/// The ink of an area whose touches a [FirmPressCircle] shows: none for a
/// touch, and [fallback] (the theme's) for a mouse, a trackpad or the
/// keyboard, by [FirmPressGate.touchInput] of [gate] when the ink starts.
class FirmPressInk extends InteractiveInkFeatureFactory {
  final FirmPressGate gate;
  final InteractiveInkFeatureFactory fallback;

  const FirmPressInk(this.gate, this.fallback);

  @override
  InteractiveInkFeature create({
    required MaterialInkController controller,
    required RenderBox referenceBox,
    required Offset position,
    required Color color,
    required TextDirection textDirection,
    bool containedInkWell = false,
    RectCallback? rectCallback,
    BorderRadius? borderRadius,
    ShapeBorder? customBorder,
    double? radius,
    VoidCallback? onRemoved,
  }) => (gate.touchInput ? NoSplash.splashFactory : fallback).create(
    controller: controller,
    referenceBox: referenceBox,
    position: position,
    color: color,
    textDirection: textDirection,
    containedInkWell: containedInkWell,
    rectCallback: rectCallback,
    borderRadius: borderRadius,
    customBorder: customBorder,
    radius: radius,
    onRemoved: onRemoved,
  );
}
