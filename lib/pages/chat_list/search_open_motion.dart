// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

/// How a search field opens out of its search button and folds back into
/// it, alike in the phone's chat list header and the app-drawn title bar.
///
/// Opening takes 400 ms (medium 4) in Material's emphasized decelerate
/// easing: the field grows from the button, its fill showing at once and
/// what it holds fading in once it is clear of the button; the title beside
/// it fades out and drifts 12 towards the start in the first 30% of it; and
/// a button that gives way to the close button shrinks, turns a quarter and
/// fades while the close button turns in. Closing runs the same motion back
/// in 250 ms (medium 1), emphasized accelerate. With animations turned off
/// in the system settings, both happen at once.
abstract final class SearchOpenMotion {
  static const Duration duration = Durations.medium4;
  static const Duration reverseDuration = Durations.medium1;
  static const Curve curve = Easing.emphasizedDecelerate;
  static const Curve reverseCurve = Easing.emphasizedAccelerate;

  /// The parts that come and go, by the share of the motion's time they
  /// take.
  static const Interval titleOut = Interval(0, 0.3, curve: Easing.standard);
  static const Interval fillIn = Interval(0, 0.1);
  static const Interval contentIn = Interval(0.15, 0.5);
  static const Interval buttonOut = Interval(0, 0.5, curve: Easing.standard);
  static const Interval closeIn = Interval(0.3, 1, curve: Easing.standard);

  /// How far the title drifts towards the start as it fades.
  static const double titleDrift = 12;

  /// A controller for the motion, at its end when [open].
  static AnimationController controller(
    TickerProvider vsync, {
    required bool open,
  }) => AnimationController(
    vsync: vsync,
    duration: duration,
    reverseDuration: reverseDuration,
    value: open ? 1 : 0,
  );

  /// How far the field has grown, with the motion's easing both ways.
  static CurvedAnimation grow(AnimationController controller) =>
      CurvedAnimation(
        parent: controller,
        curve: curve,
        reverseCurve: reverseCurve,
      );

  /// Runs [controller] to open or closed: at once with animations turned
  /// off or when [instantly], else in the motion.
  static void run(
    AnimationController controller,
    BuildContext context, {
    required bool open,
    bool instantly = false,
  }) {
    if (instantly || MediaQuery.disableAnimationsOf(context)) {
      controller.value = open ? 1 : 0;
    } else if (open) {
      controller.forward();
    } else {
      controller.reverse();
    }
  }

  /// [title] at [value] through the motion: faded and drifted towards the
  /// start of [textDirection].
  static Widget title(double value, TextDirection textDirection, Widget title) {
    final out = titleOut.transform(value);
    final towardsStart = textDirection == TextDirection.rtl ? 1 : -1;
    return Opacity(
      opacity: 1 - out,
      child: Transform.translate(
        offset: Offset(towardsStart * titleDrift * out, 0),
        child: title,
      ),
    );
  }

  /// [button] at [value] through the motion as it gives way to the close
  /// button: shrinking, turning a quarter and fading.
  static Widget button(double value, Widget button) {
    final out = buttonOut.transform(value);
    return Opacity(
      opacity: 1 - out,
      child: Transform.rotate(
        angle: out * math.pi / 2,
        child: Transform.scale(scale: 1 - out / 2, child: button),
      ),
    );
  }

  /// The close button at [value] through the motion, turning in.
  static Widget close(double value, Widget close) {
    final shown = closeIn.transform(value);
    return Opacity(
      opacity: shown,
      child: Transform.rotate(
        angle: (shown - 1) * math.pi / 2,
        child: Transform.scale(scale: 0.5 + shown / 2, child: close),
      ),
    );
  }
}
