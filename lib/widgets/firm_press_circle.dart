// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:math' as math;

import 'package:fluffychat/config/themes.dart';
import 'package:fluffychat/utils/firm_press.dart';
import 'package:material_ui/material_ui.dart';

/// Shows a firm press building up to its peek: while [gate] is armed, a
/// hard-edged circle in the pressed state layer's colour grows from where
/// the finger went down, clipped to [shape] over the area of [child], and
/// reaches the area's far corner as the peek opens at
/// [FirmPressGate.peekHold]. The area tints slightly under it.
///
/// A touch that is no longer armed before then shrinks the circle back to
/// the finger and fades it over [releaseDuration]; arming it again grows on
/// from where it is. When the peek opens the circle completes and fades,
/// under the card. A touch that never arms (a tap, a scroll, an ordinary
/// long press, a mouse, a screen without usable pressure) shows nothing.
///
/// With animations turned off ([MediaQuery.disableAnimationsOf]) an armed
/// touch shows the state layer over the whole area, still, and nothing else.
///
/// The circle is painted over the area's background and under [child], as
/// Material's own ink is.
class FirmPressCircle extends StatefulWidget {
  /// The opacity of Material 3's pressed state layer,
  /// `md.sys.state.pressed.state-layer-opacity`
  /// (https://m3.material.io/foundations/interaction/states/state-layers).
  static const double pressedOpacity = 0.10;

  /// How much of [pressedOpacity] the area takes as its tint under a full
  /// circle.
  static const double tintShare = 0.4;

  /// How long the circle takes to shrink and fade once the touch is no
  /// longer armed, or to fade once the peek opens.
  static const releaseDuration = Duration(milliseconds: 150);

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

  /// Where the finger went down, in this widget's coordinates.
  Offset _center = Offset.zero;

  /// Where, in global coordinates, the finger that [_center] is from went
  /// down.
  Offset? _down;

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
    widget.gate.changes.addListener(_changed);
  }

  @override
  void didUpdateWidget(FirmPressCircle oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.gate != widget.gate) {
      oldWidget.gate.changes.removeListener(_changed);
      widget.gate.changes.addListener(_changed);
    }
  }

  @override
  void dispose() {
    widget.gate.changes.removeListener(_changed);
    _size.dispose();
    _fade.dispose();
    super.dispose();
  }

  void _changed() {
    if (!mounted) return;
    final gate = widget.gate;
    if (MediaQuery.disableAnimationsOf(context)) {
      _size.value = 0;
      if (gate.armed != _still) setState(() => _still = gate.armed);
      return;
    }
    if (_still) setState(() => _still = false);
    if (gate.armed) {
      // A new touch starts from its own finger; the same touch armed again
      // keeps its centre.
      final box = context.findRenderObject();
      if (box is RenderBox && gate.downPosition != _down) {
        final down = _down = gate.downPosition;
        _center = box.globalToLocal(down);
        _size.value = 0;
      }
      final remaining = FirmPressGate.peekHold - gate.armedAt;
      _fade.animateTo(
        1,
        duration: const Duration(milliseconds: 50),
        curve: Curves.linear,
      );
      // The circle reaches the far corner as the peek opens. Re-armed, it
      // grows on from the size it has.
      if (remaining <= Duration.zero) {
        _size.value = 1;
      } else {
        _size.animateTo(1, duration: remaining, curve: Curves.linear);
      }
    } else if (gate.firmFired) {
      // The growth, timed to end now, is left to finish; a circle that was
      // shrinking fills the area as it fades.
      if (!_size.isAnimating || _size.status != AnimationStatus.forward) {
        _size.animateTo(
          1,
          duration: FirmPressCircle.releaseDuration,
          curve: FluffyThemes.animationCurve,
        );
      }
      _fade.animateTo(
        0,
        duration: FirmPressCircle.releaseDuration,
        curve: FluffyThemes.animationCurve,
      );
    } else {
      _size.animateTo(
        0,
        duration: FirmPressCircle.releaseDuration,
        curve: FluffyThemes.animationCurve,
      );
      _fade.animateTo(
        0,
        duration: FirmPressCircle.releaseDuration,
        curve: FluffyThemes.animationCurve,
      );
    }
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
