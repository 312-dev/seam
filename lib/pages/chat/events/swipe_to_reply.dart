// SPDX-FileCopyrightText: 2019-Present Christian Kußowski
// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:math';

import 'package:fluffychat/utils/haptics.dart';
import 'package:fluffychat/utils/merged_contacts/network_colors.dart';
import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';

class SwipeToReply extends StatefulWidget {
  final Widget child;

  /// What a swipe past the threshold does, or null where replying is not
  /// offered: [child] then does not move, and no reply mark shows.
  final void Function()? onReply;
  final bool rightToLeft;

  /// The colour of the network the reply goes out on, for the reply mark;
  /// the theme's primary container where null.
  final Color? color;

  static const double threshold = 64;

  const SwipeToReply({
    required this.child,
    required this.onReply,
    this.rightToLeft = false,
    this.color,
    super.key,
  });

  @override
  State<SwipeToReply> createState() => _SwipeToReplyState();
}

class _SwipeToReplyState extends State<SwipeToReply>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 200),
    upperBound: SwipeToReply.threshold * 1.5,
  );

  bool _thresholdReached = false;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  double get _direction {
    final ltr = Directionality.of(context) == TextDirection.ltr;
    return ltr != widget.rightToLeft ? 1 : -1;
  }

  void _onDragUpdate(DragUpdateDetails details) {
    _controller.value += details.primaryDelta! * _direction;
    final reached = _controller.value >= SwipeToReply.threshold;
    if (reached && !_thresholdReached) Haptics.instance.thresholdCrossed();
    _thresholdReached = reached;
  }

  void _onDragEnd([_]) {
    if (_thresholdReached) widget.onReply?.call();
    _thresholdReached = false;
    _controller.animateTo(0, curve: Curves.easeOut);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final markColor = widget.color ?? theme.colorScheme.primaryContainer;
    final onMarkColor = widget.color == null
        ? theme.colorScheme.onPrimaryContainer
        : NetworkColors.foregroundOn(widget.color!);
    final swipes = widget.onReply != null;
    return GestureDetector(
      // Mouse drags are left to text selection.
      supportedDevices: const {PointerDeviceKind.touch},
      onHorizontalDragUpdate: swipes ? _onDragUpdate : null,
      onHorizontalDragEnd: swipes ? _onDragEnd : null,
      onHorizontalDragCancel: swipes ? _onDragEnd : null,
      child: AnimatedBuilder(
        animation: _controller,
        child: widget.child,
        builder: (context, child) {
          final progress = min(1.0, _controller.value / SwipeToReply.threshold);
          return Stack(
            alignment: _direction > 0 ? .centerLeft : .centerRight,
            children: [
              if (progress > 0)
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16.0),
                  child: Opacity(
                    opacity: progress,
                    child: Transform.scale(
                      scale: 0.5 + progress / 2,
                      child: Material(
                        color: markColor,
                        borderRadius: BorderRadius.circular(64),
                        child: Padding(
                          padding: const EdgeInsets.all(8.0),
                          child: Icon(Icons.reply_outlined, color: onMarkColor),
                        ),
                      ),
                    ),
                  ),
                ),
              Transform.translate(
                offset: Offset(_controller.value * _direction, 0),
                child: child,
              ),
            ],
          );
        },
      ),
    );
  }
}
