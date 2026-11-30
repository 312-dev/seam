// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:fluffychat/utils/online_status.dart';
import 'package:flutter/rendering.dart';
import 'package:material_ui/material_ui.dart';

/// [line] on one line where there is little room: only its game is cut off
/// when it does not fit, or its end when the rest alone does not. A screen
/// reader hears all of it. It may be asked for its intrinsic size, as menus
/// do.
class OnlineStatusText extends StatelessWidget {
  final OnlineStatusShortLine line;
  final TextStyle? style;

  const OnlineStatusText(this.line, {this.style, super.key});

  @override
  Widget build(BuildContext context) {
    final start = _measure(context, line.start);
    final game = _measure(context, line.game);
    final end = _measure(context, line.end);
    final fixed = start.width + end.width;
    return Semantics(
      label: line.start + line.game + line.end,
      excludeSemantics: true,
      child: _Intrinsic(
        // Measured, as a LayoutBuilder has no intrinsic size.
        size: Size(fixed + game.width, game.height),
        child: LayoutBuilder(
          builder: (context, constraints) => fixed > constraints.maxWidth
              ? _part(line.start + line.game + line.end)
              : Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (line.start.isNotEmpty) _part(line.start),
                    Flexible(child: _part(line.game)),
                    if (line.end.isNotEmpty) _part(line.end),
                  ],
                ),
        ),
      ),
    );
  }

  /// How large [text] is as [_part] draws it.
  Size _measure(BuildContext context, String text) {
    if (text.isEmpty) return Size.zero;
    final painter = TextPainter(
      text: TextSpan(
        text: text,
        style: DefaultTextStyle.of(context).style
            .merge(style)
            .merge(
              MediaQuery.boldTextOf(context)
                  ? const TextStyle(fontWeight: FontWeight.bold)
                  : null,
            ),
      ),
      textDirection: Directionality.of(context),
      textScaler: MediaQuery.textScalerOf(context),
      maxLines: 1,
    )..layout();
    final size = painter.size;
    painter.dispose();
    return size;
  }

  Widget _part(String text) => Text(
    text,
    maxLines: 1,
    softWrap: false,
    overflow: TextOverflow.ellipsis,
    style: style,
  );
}

/// Answers for [child]'s intrinsic and dry size with [size].
class _Intrinsic extends SingleChildRenderObjectWidget {
  final Size size;

  const _Intrinsic({required this.size, required super.child});

  @override
  RenderObject createRenderObject(BuildContext context) =>
      _RenderIntrinsic(size);

  @override
  void updateRenderObject(
    BuildContext context,
    covariant _RenderIntrinsic renderObject,
  ) => renderObject.intrinsic = size;
}

class _RenderIntrinsic extends RenderProxyBox {
  Size _intrinsic;

  _RenderIntrinsic(this._intrinsic);

  set intrinsic(Size intrinsic) {
    if (intrinsic == _intrinsic) return;
    _intrinsic = intrinsic;
    markNeedsLayout();
  }

  @override
  double computeMinIntrinsicWidth(double height) => 0;

  @override
  double computeMaxIntrinsicWidth(double height) => _intrinsic.width;

  @override
  double computeMinIntrinsicHeight(double width) => _intrinsic.height;

  @override
  double computeMaxIntrinsicHeight(double width) => _intrinsic.height;

  @override
  Size computeDryLayout(BoxConstraints constraints) =>
      constraints.constrain(_intrinsic);
}
