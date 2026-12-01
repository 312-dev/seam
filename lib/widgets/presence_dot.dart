// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:fluffychat/config/themes.dart';
import 'package:flutter/rendering.dart';
import 'package:material_ui/material_ui.dart';

/// [child], a round avatar, with an online dot in its corner, by default
/// where and as large as an Avatar's own. The avatar is cut out around the dot, so the
/// ring is whatever is behind the avatar: an app bar's color changes as
/// content scrolls under it. A null [color] shows no dot and cuts nothing.
///
/// The dot is not part of [child], so a [Hero] in there flies without it.
/// It is not a screen reader stop: something else says the status. Nor is it
/// a target of its own: a tap on it or its ring is a tap on [child].
class PresenceDot extends StatefulWidget {
  final Color? color;
  final Widget child;

  final double dotSize;

  /// How far the cut-out reaches around the dot.
  final double ringWidth;

  /// How far the ring reaches past the avatar's corner.
  final double overhang;

  const PresenceDot({
    required this.color,
    required this.child,
    this.dotSize = 10,
    this.ringWidth = 3,
    this.overhang = 3,
    super.key,
  });

  double get ringSize => dotSize + 2 * ringWidth;

  @override
  State<PresenceDot> createState() => _PresenceDotState();
}

class _PresenceDotState extends State<PresenceDot> {
  /// Kept while the dot shrinks away.
  late Color? _color = widget.color;

  @override
  void didUpdateWidget(covariant PresenceDot oldWidget) {
    super.didUpdateWidget(oldWidget);
    _color = widget.color ?? _color;
  }

  @override
  Widget build(BuildContext context) => TweenAnimationBuilder<double>(
    tween: Tween(end: widget.color == null ? 0 : 1),
    duration: FluffyThemes.animationDuration,
    curve: FluffyThemes.animationCurve,
    builder: (context, shown, child) => Stack(
      clipBehavior: Clip.none,
      children: [
        _Cutout(
          clipper: _DotHole(
            shown,
            ringSize: widget.ringSize,
            overhang: widget.overhang,
          ),
          clipBehavior: shown == 0 ? Clip.none : Clip.antiAlias,
          child: child,
        ),
        if (shown > 0)
          Positioned(
            right: -widget.overhang,
            bottom: -widget.overhang,
            width: widget.ringSize,
            height: widget.ringSize,
            child: IgnorePointer(
              child: Center(
                child: Transform.scale(
                  scale: shown,
                  child: AnimatedContainer(
                    duration: FluffyThemes.animationDuration,
                    curve: FluffyThemes.animationCurve,
                    width: widget.dotSize,
                    height: widget.dotSize,
                    decoration: BoxDecoration(
                      color: _color,
                      shape: BoxShape.circle,
                    ),
                  ),
                ),
              ),
            ),
          ),
      ],
    ),
    child: widget.child,
  );
}

/// Everything but the dot's ring, grown to [shown] of its size.
class _DotHole extends CustomClipper<Path> {
  final double shown;

  final double ringSize;
  final double overhang;

  const _DotHole(this.shown, {required this.ringSize, required this.overhang});

  @override
  Path getClip(Size size) {
    final toCenter = ringSize / 2 - overhang;
    return Path()
      ..fillType = PathFillType.evenOdd
      ..addRect((Offset.zero & size).inflate(ringSize))
      ..addOval(
        Rect.fromCircle(
          center: size.bottomRight(Offset(-toCenter, -toCenter)),
          radius: ringSize / 2 * shown,
        ),
      );
  }

  @override
  bool shouldReclip(_DotHole oldClipper) =>
      oldClipper.shown != shown ||
      oldClipper.ringSize != ringSize ||
      oldClipper.overhang != overhang;
}

/// A [ClipPath] that only cuts what is painted: what it cuts away still takes
/// taps.
class _Cutout extends ClipPath {
  const _Cutout({super.clipper, super.clipBehavior, super.child});

  @override
  RenderClipPath createRenderObject(BuildContext context) =>
      _RenderCutout(clipper: clipper, clipBehavior: clipBehavior);
}

class _RenderCutout extends RenderClipPath {
  _RenderCutout({super.clipper, super.clipBehavior});

  @override
  bool hitTest(BoxHitTestResult result, {required Offset position}) {
    if (!size.contains(position)) return false;
    if (!hitTestChildren(result, position: position)) return false;
    result.add(BoxHitTestEntry(this, position));
    return true;
  }
}
