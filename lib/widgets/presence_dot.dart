// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:fluffychat/config/themes.dart';
import 'package:material_ui/material_ui.dart';

/// [child], a round avatar, with an online dot in its corner, where and as
/// large as an Avatar's own. The avatar is cut out around the dot, so the
/// ring is whatever is behind the avatar: an app bar's color changes as
/// content scrolls under it. A null [color] shows no dot and cuts nothing.
///
/// The dot is not part of [child], so a [Hero] in there flies without it.
/// It is not a screen reader stop: something else says the status.
class PresenceDot extends StatefulWidget {
  final Color? color;
  final Widget child;

  const PresenceDot({required this.color, required this.child, super.key});

  static const ringSize = 16.0;
  static const dotSize = 10.0;
  static const overhang = 3.0;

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
        ClipPath(
          clipper: _DotHole(shown),
          clipBehavior: shown == 0 ? Clip.none : Clip.antiAlias,
          child: child,
        ),
        if (shown > 0)
          Positioned(
            right: -PresenceDot.overhang,
            bottom: -PresenceDot.overhang,
            width: PresenceDot.ringSize,
            height: PresenceDot.ringSize,
            child: Center(
              child: Transform.scale(
                scale: shown,
                child: AnimatedContainer(
                  duration: FluffyThemes.animationDuration,
                  curve: FluffyThemes.animationCurve,
                  width: PresenceDot.dotSize,
                  height: PresenceDot.dotSize,
                  decoration: BoxDecoration(
                    color: _color,
                    shape: BoxShape.circle,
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

  const _DotHole(this.shown);

  @override
  Path getClip(Size size) {
    const toCenter = PresenceDot.ringSize / 2 - PresenceDot.overhang;
    return Path()
      ..fillType = PathFillType.evenOdd
      ..addRect((Offset.zero & size).inflate(PresenceDot.ringSize))
      ..addOval(
        Rect.fromCircle(
          center: size.bottomRight(const Offset(-toCenter, -toCenter)),
          radius: PresenceDot.ringSize / 2 * shown,
        ),
      );
  }

  @override
  bool shouldReclip(_DotHole oldClipper) => oldClipper.shown != shown;
}
