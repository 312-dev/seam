// SPDX-FileCopyrightText: 2019-Present Christian Kußowski
// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:math' as math;

import 'package:fluffychat/config/setting_keys.dart';
import 'package:fluffychat/config/themes.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pages/chat_list/title_bar_search.dart';
import 'package:fluffychat/utils/platform_infos.dart';
import 'package:fluffychat/widgets/layouts/below_banner.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

/// How wide the chat list is in column mode. The person sets it with the
/// handle on the list's edge with the chat card, and it is kept per device
/// ([AppSettings.chatListWidth]) for the chat list and settings alike.
abstract final class ChatListWidth {
  /// The width it starts at, which a double-click on the handle goes back
  /// to.
  static const double standard = FluffyThemes.columnWidth;

  /// The narrowest: an avatar, a name with the time beside it and one line
  /// of preview still fit, and the header's filter title and search.
  static const double min = 300;

  /// The widest, past which a row is mostly empty space.
  static const double max = 560;

  /// What an arrow key moves the handle by, and with Shift.
  static const double step = 8;
  static const double bigStep = 40;

  /// The widest the list may be in a [window] that wide: wider than the
  /// standard only as far as the card keeps the standard width too, so the
  /// card is never narrower than it is with the list at the standard.
  static double maxFor(double window, {required bool rail}) => math.max(
    standard,
    math.min(
      max,
      window -
          (rail ? FluffyThemes.navRailWidth : 0) -
          TwoColumnLayout.cardInset -
          FluffyThemes.columnWidth,
    ),
  );

  /// What a stored [width] shows as in a [window] that wide: a width above
  /// the standard gives way first as the window narrows, down to the
  /// standard, so the card keeps the standard width too, or, where the
  /// window has no room for that, the width it has with the list at the
  /// standard. A narrower one stays as it is.
  static double effective(double width, double window, {required bool rail}) {
    final stored = width.clamp(min, max);
    if (stored <= standard) return stored;
    return math.min(stored, maxFor(window, rail: rail));
  }
}

/// The column-mode layout: [mainView] (the rail and chat list, or settings)
/// on the base surface, [ChatListWidth] wide, and [sideView] as a floating
/// card on surfaceContainerLow, inset from the right and bottom window
/// edges. Under the app-drawn title bar, which lies over the top of the
/// window, the card starts below the bar so its top corners stay in sight.
/// A banner, such as What's new after an update, shows across the whole
/// window, and both columns start right below it (see [BelowBanner]).
///
/// A handle on the edge between the two adjusts the list's width: dragged,
/// with the arrow keys (Shift for bigger steps, Home and End for the
/// ends), and with a double-click, Enter or Space between the standard
/// width and the one before. With a mouse it shows over the edge; on a
/// tablet it always shows.
class TwoColumnLayout extends StatefulWidget {
  /// Gap between the card and the right and bottom window edges.
  static const double cardInset = 8.0;
  static const double cardRadius = 16.0;

  final Widget mainView;
  final Widget sideView;
  final bool hasNavigationRail;

  const TwoColumnLayout({
    super.key,
    required this.mainView,
    required this.sideView,
    this.hasNavigationRail = true,
  });

  @override
  State<TwoColumnLayout> createState() => _TwoColumnLayoutState();
}

class _TwoColumnLayoutState extends State<TwoColumnLayout> {
  /// The stored width; what shows is [ChatListWidth.effective] of it.
  double _width = AppSettings.chatListWidth.value;

  /// Where a drag has taken the width, unclamped, since it started.
  double? _dragged;

  bool get _rail => widget.hasNavigationRail;

  double get _window => MediaQuery.sizeOf(context).width;

  double get _shown => ChatListWidth.effective(_width, _window, rail: _rail);

  void _set(double width, {bool save = true}) {
    final next = width.clamp(
      ChatListWidth.min,
      ChatListWidth.maxFor(_window, rail: _rail),
    );
    setState(() => _width = next);
    if (save) AppSettings.chatListWidth.setItem(next);
  }

  /// Between the standard width and the one before it.
  void _toggle() {
    final shown = _shown;
    if (shown != ChatListWidth.standard) {
      AppSettings.chatListCustomWidth.setItem(shown);
      _set(ChatListWidth.standard);
    } else {
      _set(AppSettings.chatListCustomWidth.value);
    }
  }

  void _dragStart() => _dragged = _shown;

  void _dragUpdate(double dx) {
    final dragged = (_dragged ?? _shown) + dx;
    _dragged = dragged;
    _set(dragged, save: false);
  }

  void _dragEnd() {
    _dragged = null;
    AppSettings.chatListWidth.setItem(_width);
  }

  KeyEventResult _key(KeyEvent event) {
    if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
      return KeyEventResult.ignored;
    }
    final step = HardwareKeyboard.instance.isShiftPressed
        ? ChatListWidth.bigStep
        : ChatListWidth.step;
    switch (event.logicalKey) {
      case LogicalKeyboardKey.arrowRight:
        _set(_shown + step);
      case LogicalKeyboardKey.arrowLeft:
        _set(_shown - step);
      case LogicalKeyboardKey.home:
        _set(ChatListWidth.min);
      case LogicalKeyboardKey.end:
        _set(ChatListWidth.maxFor(_window, rail: _rail));
      case LogicalKeyboardKey.enter ||
          LogicalKeyboardKey.numpadEnter ||
          LogicalKeyboardKey.space:
        if (event is KeyDownEvent) _toggle();
      default:
        return KeyEventResult.ignored;
    }
    return KeyEventResult.handled;
  }

  @override
  Widget build(BuildContext context) {
    final cardTheme = FluffyThemes.cardPaneTheme(Theme.of(context));
    final shown = _shown;
    final edge = shown + (_rail ? FluffyThemes.navRailWidth : 0);

    // A banner shows across the whole window, above both columns.
    return ScaffoldMessenger(
      child: BelowBanner(
        builder: (body) => Scaffold(body: body),
        body: Builder(
          builder: (context) {
            // The app-drawn title bar adds its height to the top padding,
            // which a banner over the columns already keeps clear of.
            final barHeight = TitleBarSearch.maybeOf(context) == null
                ? 0.0
                : MediaQuery.paddingOf(context).top;
            return Stack(
              fit: StackFit.expand,
              children: [
                Row(
                  children: [
                    Container(
                      clipBehavior: Clip.antiAlias,
                      decoration: const BoxDecoration(),
                      width: edge,
                      child: widget.mainView,
                    ),
                    Expanded(
                      child: Padding(
                        padding: EdgeInsets.only(
                          top: barHeight,
                          right: TwoColumnLayout.cardInset,
                          bottom: TwoColumnLayout.cardInset,
                        ),
                        child: Theme(
                          data: cardTheme,
                          child: ClipRRect(
                            borderRadius: BorderRadius.circular(
                              TwoColumnLayout.cardRadius,
                            ),
                            child: Material(
                              color: cardTheme.colorScheme.surface,
                              // The card already starts below the bar.
                              child: MediaQuery.removePadding(
                                context: context,
                                removeTop: barHeight > 0,
                                child: widget.sideView,
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
                _WidthHandle(
                  edge: edge,
                  top: barHeight,
                  width: shown,
                  touch: PlatformInfos.isMobile,
                  maxWidth: ChatListWidth.maxFor(_window, rail: _rail),
                  onDragStart: _dragStart,
                  onDragUpdate: _dragUpdate,
                  onDragEnd: _dragEnd,
                  onToggle: _toggle,
                  onKey: _key,
                  onStep: (step) => _set(shown + step),
                ),
              ],
            );
          },
        ),
      ),
    );
  }
}

/// The handle on the edge between the list and the card: the bottom
/// sheet's drag handle (md.comp.sheet.bottom.docked.drag-handle, 32 by 4
/// dp, on-surface-variant) turned upright, in the margin between the rows
/// and the card, centred on the card's height. With a mouse it shows over a
/// 12 dp strip on the edge, with the resize cursor; on a tablet it always
/// shows, with a 48 dp target. While dragged it is on-surface and 48 tall.
class _WidthHandle extends StatefulWidget {
  /// Where the list ends and the card begins.
  final double edge;
  final double top;

  /// The list's width, and the widest it may be.
  final double width;
  final double maxWidth;

  final bool touch;
  final void Function() onDragStart;
  final void Function(double dx) onDragUpdate;
  final void Function() onDragEnd;
  final void Function() onToggle;
  final KeyEventResult Function(KeyEvent event) onKey;
  final void Function(double step) onStep;

  const _WidthHandle({
    required this.edge,
    required this.top,
    required this.width,
    required this.maxWidth,
    required this.touch,
    required this.onDragStart,
    required this.onDragUpdate,
    required this.onDragEnd,
    required this.onToggle,
    required this.onKey,
    required this.onStep,
  });

  /// The handle sits this far into the list's margin from the edge.
  static const double offset = 4;
  static const double thickness = 4;
  static const double length = 32;
  static const double draggedLength = 48;

  /// The strip a mouse finds it on: this much into the list's margin, and
  /// the rest over the card's edge.
  static const double pointerReachIn = 8;
  static const double pointerWidth = 12;
  static const double touchWidth = 48;

  @override
  State<_WidthHandle> createState() => _WidthHandleState();
}

class _WidthHandleState extends State<_WidthHandle> {
  bool _hovered = false;
  bool _dragging = false;
  bool _focused = false;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final touch = widget.touch;
    final hitWidth = touch
        ? _WidthHandle.touchWidth
        : _WidthHandle.pointerWidth;
    final reachIn = touch
        ? _WidthHandle.touchWidth / 2
        : _WidthHandle.pointerReachIn;
    final shows = touch || _hovered || _dragging || _focused;
    final emphasised = _dragging || _focused;
    String value(double width) => width.round().toString();
    const step = ChatListWidth.step;
    return Positioned(
      key: const ValueKey('chat-list-width-handle'),
      left: widget.edge - reachIn,
      top: widget.top,
      bottom: TwoColumnLayout.cardInset,
      width: hitWidth,
      child: Semantics(
        slider: true,
        label: L10n.of(context).chatListWidth,
        value: value(widget.width),
        increasedValue: value(math.min(widget.width + step, widget.maxWidth)),
        decreasedValue: value(math.max(widget.width - step, ChatListWidth.min)),
        onIncrease: () => widget.onStep(step),
        onDecrease: () => widget.onStep(-step),
        child: Focus(
          onFocusChange: (focused) => setState(() => _focused = focused),
          onKeyEvent: (_, event) => widget.onKey(event),
          child: MouseRegion(
            cursor: SystemMouseCursors.resizeColumn,
            onEnter: (_) => setState(() => _hovered = true),
            onExit: (_) => setState(() => _hovered = false),
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              // The slider's own increase and decrease stand in for these.
              excludeFromSemantics: true,
              dragStartBehavior: DragStartBehavior.down,
              onHorizontalDragStart: (_) {
                setState(() => _dragging = true);
                widget.onDragStart();
              },
              onHorizontalDragUpdate: (details) =>
                  widget.onDragUpdate(details.delta.dx),
              onHorizontalDragEnd: (_) {
                setState(() => _dragging = false);
                widget.onDragEnd();
              },
              onHorizontalDragCancel: () {
                setState(() => _dragging = false);
                widget.onDragEnd();
              },
              onDoubleTap: widget.onToggle,
              child: Stack(
                children: [
                  Positioned(
                    left:
                        reachIn -
                        _WidthHandle.offset -
                        _WidthHandle.thickness / 2,
                    top: 0,
                    bottom: 0,
                    width: _WidthHandle.thickness,
                    child: Center(
                      child: AnimatedOpacity(
                        opacity: shows ? 1 : 0,
                        duration: FluffyThemes.animationDuration,
                        child: AnimatedContainer(
                          duration: FluffyThemes.animationDuration,
                          curve: FluffyThemes.animationCurve,
                          width: _WidthHandle.thickness,
                          height: _dragging
                              ? _WidthHandle.draggedLength
                              : _WidthHandle.length,
                          decoration: ShapeDecoration(
                            shape: const StadiumBorder(),
                            color: emphasised
                                ? theme.colorScheme.onSurface
                                : theme.colorScheme.onSurfaceVariant,
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
