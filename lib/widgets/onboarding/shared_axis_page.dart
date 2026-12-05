// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:material_ui/material_ui.dart';

/// A page that enters and leaves with Material's shared axis X pattern,
/// the motion between the steps of the sign-in flow, or, while [instant],
/// without a transition, as pages do beside the chat list in a wide
/// window.
///
/// Going forward, the page underneath slides [SharedAxisTransition.shift]
/// dp to the left as it fades out in the first 35% of the transition, and
/// this page slides in the same distance from the right and fades in over
/// the rest. Going back plays it in reverse.
///
/// One page type in both layouts, so a step and what it holds stay when
/// the window crosses the two-column width.
class SharedAxisPage<T> extends Page<T> {
  final Widget child;

  /// Whether the page comes and goes without a transition. Read from the
  /// route's newest page, so a route that stays through a change of layout
  /// follows it.
  final bool instant;

  const SharedAxisPage({
    required this.child,
    this.instant = false,
    super.key,
    super.restorationId,
  });

  @override
  Route<T> createRoute(BuildContext context) =>
      _SharedAxisPageRoute<T>(page: this);
}

class _SharedAxisPageRoute<T> extends PageRoute<T> {
  _SharedAxisPageRoute({required SharedAxisPage<T> page})
    : super(settings: page);

  SharedAxisPage<T> get _page => settings as SharedAxisPage<T>;

  @override
  Duration get transitionDuration =>
      _page.instant ? Duration.zero : SharedAxisTransition.duration;

  @override
  Color? get barrierColor => null;

  @override
  String? get barrierLabel => null;

  @override
  bool get maintainState => true;

  @override
  Widget buildPage(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
  ) => Semantics(
    scopesRoute: true,
    explicitChildNodes: true,
    child: _page.child,
  );

  @override
  Widget buildTransitions(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) => _page.instant
      ? child
      : SharedAxisTransition(
          animation: animation,
          secondaryAnimation: secondaryAnimation,
          child: child,
        );

  // The animation reads its durations when it is made; a page that moved
  // between layouts since then comes and goes as the one it is in now.
  @override
  TickerFuture didPush() {
    controller?.duration = transitionDuration;
    return super.didPush();
  }

  @override
  bool didPop(T? result) {
    controller?.reverseDuration = reverseTransitionDuration;
    return super.didPop(result);
  }
}

class SharedAxisTransition extends StatelessWidget {
  final Animation<double> animation;
  final Animation<double> secondaryAnimation;
  final Widget child;

  const SharedAxisTransition({
    super.key,
    required this.animation,
    required this.secondaryAnimation,
    required this.child,
  });

  static const Duration duration = Duration(milliseconds: 400);
  static const double shift = 30;

  /// How far through the transition the outgoing page is gone and the
  /// incoming one starts to appear.
  static const double crossover = .35;

  @override
  Widget build(BuildContext context) {
    final surface = Theme.of(context).colorScheme.surface;
    return AnimatedBuilder(
      animation: Listenable.merge([animation, secondaryAnimation]),
      child: child,
      builder: (context, child) {
        final t = animation.value;
        final out = secondaryAnimation.value;
        final slideIn = Curves.easeInOutCubicEmphasized.transform(t);
        final slideOut = Curves.easeInOutCubicEmphasized.transform(out);
        final fadeIn = ((t - crossover) / (1 - crossover)).clamp(0.0, 1.0);
        final fadeOut = 1 - (out / crossover).clamp(0.0, 1.0);
        final direction = Directionality.of(context) == TextDirection.rtl
            ? -1.0
            : 1.0;
        // The incoming page's surface covers the outgoing page as that
        // fades, so nothing but surface shows between the two.
        final cover = (t / crossover).clamp(0.0, 1.0);
        return ColoredBox(
          color: surface.withValues(alpha: t >= 1 ? 1 : cover),
          child: Opacity(
            opacity: fadeIn * fadeOut,
            child: Transform.translate(
              offset: Offset(direction * shift * ((1 - slideIn) - slideOut), 0),
              child: child,
            ),
          ),
        );
      },
    );
  }
}
