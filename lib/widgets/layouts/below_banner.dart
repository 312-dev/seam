// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:material_ui/material_ui.dart';

/// A [Scaffold] with no app bar, built by [builder] around [body], with the
/// body's top padding cut by however far the body starts below the top of
/// the scaffold.
///
/// A [MaterialBanner] shown through the [ScaffoldMessenger] (What's new
/// after an update, or an update to install) runs from the top of a
/// scaffold with no app bar and keeps its content clear of the top padding
/// itself: the status bar, or the app-drawn title bar on the desktop. The
/// scaffold lays the body out below the banner but leaves the body's top
/// padding as it was, so a header or card that keeps clear of it would
/// leave that height again, empty, below the banner. While the banner
/// slides in, only the part of the padding it does not cover yet stays, so
/// what is below follows its bottom edge.
///
/// The chat list's scaffold and the two-column layout's, which shows the
/// banner across the whole window in column mode, are built with it.
class BelowBanner extends StatelessWidget {
  final Widget body;
  final Widget Function(Widget body) builder;

  const BelowBanner({required this.body, required this.builder, super.key});

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, scaffold) {
      // A scaffold with no app bar or bottom widgets ends its body at its
      // own bottom less the keyboard, so what the body's height falls
      // short of that is what sits above it: the banner.
      final keyboard = MediaQuery.viewInsetsOf(context).bottom;
      return builder(
        LayoutBuilder(
          builder: (context, constraints) {
            final above = scaffold.maxHeight.isFinite
                ? (scaffold.maxHeight - keyboard - constraints.maxHeight).clamp(
                    0.0,
                    double.infinity,
                  )
                : 0.0;
            // Always wrapped, so what is below keeps its state and scroll
            // offset as a banner comes and goes.
            final metrics = MediaQuery.of(context);
            double cut(double top) => (top - above).clamp(0.0, top);
            return MediaQuery(
              data: metrics.copyWith(
                padding: metrics.padding.copyWith(
                  top: cut(metrics.padding.top),
                ),
                viewPadding: metrics.viewPadding.copyWith(
                  top: cut(metrics.viewPadding.top),
                ),
              ),
              child: body,
            );
          },
        ),
      );
    },
  );
}
