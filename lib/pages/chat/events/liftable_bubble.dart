// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:material_ui/material_ui.dart';

/// A message's bubble as its menu lifts it out of the timeline (see
/// showMessageContextMenu): the menu draws a picture of the bubble over the
/// dimmed chat and hides the bubble itself meanwhile, so that the picture
/// can move away from it and back.
///
/// [builder] builds the bubble, given the handle the menu lifts it by.
class LiftableBubble extends StatefulWidget {
  /// Whether the bubble stands at the right of the chat, as the user's own
  /// do. The menu lines its reactions and actions up with that edge.
  final bool alignRight;

  final Widget Function(BuildContext context, LiftableBubbleState bubble)
  builder;

  const LiftableBubble({
    required this.alignRight,
    required this.builder,
    super.key,
  });

  @override
  State<LiftableBubble> createState() => LiftableBubbleState();
}

class LiftableBubbleState extends State<LiftableBubble> {
  bool _lifted = false;

  bool get alignRight => widget.alignRight;

  /// Whether the menu is drawing the bubble, which hides it here.
  bool get lifted => _lifted;

  set lifted(bool value) {
    if (!mounted || value == _lifted) return;
    setState(() => _lifted = value);
  }

  RenderRepaintBoundary? get _boundary {
    if (!mounted) return null;
    final boundary = context.findRenderObject();
    return boundary is RenderRepaintBoundary &&
            boundary.attached &&
            boundary.hasSize
        ? boundary
        : null;
  }

  /// Where the bubble is in [ancestor]'s coordinates, or null while it is
  /// not laid out.
  Rect? rectIn(RenderBox ancestor) {
    final boundary = _boundary;
    if (boundary == null) return null;
    return MatrixUtils.transformRect(
      boundary.getTransformTo(ancestor),
      Offset.zero & boundary.size,
    );
  }

  /// A picture of the bubble as it was last painted, [pixelRatio] pixels to
  /// the logical pixel, or null while it is not laid out. The caller
  /// disposes of it.
  ui.Image? snapshot(double pixelRatio) =>
      _boundary?.toImageSync(pixelRatio: pixelRatio);

  @override
  Widget build(BuildContext context) => RepaintBoundary(
    child: Opacity(
      opacity: _lifted ? 0 : 1,
      child: widget.builder(context, this),
    ),
  );
}
