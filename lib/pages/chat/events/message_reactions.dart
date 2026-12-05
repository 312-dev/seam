// SPDX-FileCopyrightText: 2019-Present Christian Kußowski
// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:math';

import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pages/chat/events/reactors_sheet.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/scheduler.dart';
import 'package:material_ui/material_ui.dart';
import 'package:matrix/matrix.dart' hide Notification;

// Reaction motion follows the Material 3 easing and duration tokens
// (m3.material.io/styles/motion/easing-and-duration): what appears or grows
// takes medium2 (300ms), what leaves takes short4 (200ms) with emphasized
// accelerate. A CurvedAnimation applies its reverseCurve to the controller
// value as it runs from 1 back to 0, so an exit that starts slowly and
// leaves at full speed is the flipped accelerate curve.
const Duration _enterDuration = Durations.medium2;
const Duration _exitDuration = Durations.short4;
final Curve _exitCurve = Easing.emphasizedAccelerate.flipped;

class MessageReactions extends StatelessWidget {
  final Event event;
  final Timeline timeline;

  const MessageReactions(this.event, this.timeline, {super.key});

  /// Whether [event] has a reaction to show. The timeline keeps an empty set
  /// for a message whose last reaction was removed, so the set existing is
  /// not enough.
  static bool any(Event event, Timeline timeline) => event
      .aggregatedEvents(timeline, RelationshipTypes.reaction)
      .any((e) => reactionKeyOf(e) != null);

  @override
  Widget build(BuildContext context) {
    final reactionList = reactionGroups(event, timeline);
    final ownMessage = event.senderId == event.room.client.userID;
    // Tapping a chip, or pressing it long, shows who reacted. Reactions are
    // added from the message's menu, and a user's own is removed from its row
    // in that sheet, so a stray tap on someone else's chip changes nothing.
    void showReactors(String key) => showReactorsSheet(
      context: context,
      event: event,
      timeline: timeline,
      initialKey: key,
    );
    return _ReactionChips(
      alignEnd: ownMessage,
      chips: [
        for (final r in reactionList)
          _ChipData(
            entry: r,
            onTap: () => showReactors(r.key),
            onLongPress: () => showReactors(r.key),
          ),
      ],
    );
  }
}

class _ChipData {
  final ReactionGroup entry;
  final void Function() onTap;
  final void Function() onLongPress;

  const _ChipData({
    required this.entry,
    required this.onTap,
    required this.onLongPress,
  });
}

/// One chip on screen and the animation that grows it in or shrinks it out.
class _ChipSlot {
  _ChipData data;
  final AnimationController controller;
  late final CurvedAnimation animation = CurvedAnimation(
    parent: controller,
    curve: Easing.emphasizedDecelerate,
    reverseCurve: _exitCurve,
  );

  /// Set while the chip's reaction is gone and the chip shrinks away.
  bool leaving = false;

  _ChipSlot(this.data, this.controller);

  void dispose() {
    animation.dispose();
    controller.dispose();
  }
}

/// The row of reaction chips. Chips shown when the row is built appear at
/// once; a reaction key added later grows in and fades up, and a key that
/// goes shrinks out from where it stood before it is dropped.
class _ReactionChips extends StatefulWidget {
  final List<_ChipData> chips;
  final bool alignEnd;

  const _ReactionChips({required this.chips, required this.alignEnd});

  @override
  State<_ReactionChips> createState() => _ReactionChipsState();
}

class _ReactionChipsState extends State<_ReactionChips>
    with TickerProviderStateMixin {
  late List<_ChipSlot> _slots = [
    for (final chip in widget.chips) _slot(chip, shown: true),
  ];

  /// Read from the last build; didUpdateWidget runs before the next one.
  bool _reduceMotion = false;

  _ChipSlot _slot(_ChipData data, {required bool shown}) => _ChipSlot(
    data,
    AnimationController(
      vsync: this,
      duration: _enterDuration,
      reverseDuration: _exitDuration,
      value: shown ? 1 : 0,
    ),
  );

  @override
  void didUpdateWidget(covariant _ReactionChips oldWidget) {
    super.didUpdateWidget(oldWidget);
    final previous = {for (final slot in _slots) slot.data.entry.key: slot};
    final next = <_ChipSlot>[];
    for (final chip in widget.chips) {
      var slot = previous.remove(chip.entry.key);
      if (slot == null) {
        slot = _slot(chip, shown: _reduceMotion);
        slot.controller.forward();
      } else {
        slot.data = chip;
        if (slot.leaving) {
          slot.leaving = false;
          slot.controller.forward();
        }
      }
      next.add(slot);
    }
    for (final slot in previous.values) {
      if (_reduceMotion) {
        slot.dispose();
        continue;
      }
      next.insert(min(_slots.indexOf(slot), next.length), slot);
      if (slot.leaving) continue;
      slot.leaving = true;
      // The future only completes when the exit runs to its end, not when
      // the reaction comes back and forward() interrupts it.
      slot.controller.reverse().then((_) {
        if (!mounted || !slot.leaving) return;
        setState(() => _slots.remove(slot));
        slot.dispose();
      });
    }
    _slots = next;
  }

  @override
  void dispose() {
    for (final slot in _slots) {
      slot.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    _reduceMotion = MediaQuery.disableAnimationsOf(context);
    return Wrap(
      spacing: 4.0,
      runSpacing: 4.0,
      alignment: widget.alignEnd ? WrapAlignment.end : WrapAlignment.start,
      children: [
        for (final slot in _slots)
          SizeTransition(
            key: ValueKey(slot.data.entry.key),
            axis: Axis.horizontal,
            sizeFactor: slot.animation,
            child: ScaleTransition(
              scale: slot.animation,
              child: FadeTransition(
                opacity: slot.animation,
                child: IgnorePointer(
                  ignoring: slot.leaving,
                  child: _Reaction(
                    reactionKey: slot.data.entry.key,
                    count: slot.data.entry.count,
                    reacted: slot.data.entry.reacted,
                    onTap: slot.data.onTap,
                    onLongPress: slot.data.onLongPress,
                  ),
                ),
              ),
            ),
          ),
      ],
    );
  }
}

class _Reaction extends StatelessWidget {
  final String reactionKey;
  final int count;
  final bool? reacted;
  final void Function()? onTap;
  final void Function()? onLongPress;

  const _Reaction({
    required this.reactionKey,
    required this.count,
    required this.reacted,
    required this.onTap,
    required this.onLongPress,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final reduceMotion = MediaQuery.disableAnimationsOf(context);

    final content = ReactionGlyph(reactionKey);
    // A pill as tall as [reactionChipHeight], ringed in the page colour so it
    // stands apart from the bubble it overlaps. The user's own reactions fill
    // with the secondary container colour.
    final borderRadius = BorderRadius.circular(reactionChipHeight / 2);
    final foreground = reacted == true
        ? theme.colorScheme.onSecondaryContainer
        : theme.colorScheme.onSurface;
    final spoken = L10n.of(context).reactionChipLabel(
      reactionKey.startsWith('mxc://')
          ? L10n.of(context).customEmoji
          : reactionKey,
      count,
    );
    return Semantics(
      button: true,
      label: spoken,
      onTap: onTap,
      onLongPress: onLongPress,
      excludeSemantics: true,
      child: Material(
        color: reacted == true
            ? theme.colorScheme.secondaryContainer
            : theme.colorScheme.surfaceContainerHighest,
        shape: RoundedRectangleBorder(
          borderRadius: borderRadius,
          side: BorderSide(color: theme.colorScheme.surface, width: 2),
        ),
        child: InkWell(
          onTap: () => onTap != null ? onTap!() : null,
          onLongPress: () => onLongPress != null ? onLongPress!() : null,
          customBorder: RoundedRectangleBorder(borderRadius: borderRadius),
          child: Container(
            constraints: const BoxConstraints(
              minWidth: reactionChipHeight,
              minHeight: reactionChipHeight,
              maxHeight: reactionChipHeight,
            ),
            padding: const EdgeInsets.symmetric(horizontal: 6),
            // The count shows from two up. A new number fades and scales in
            // over the old one while the chip resizes to fit it.
            child: AnimatedSize(
              duration: reduceMotion ? Duration.zero : _enterDuration,
              curve: Easing.emphasizedDecelerate,
              child: Row(
                mainAxisSize: .min,
                mainAxisAlignment: .center,
                children: [
                  content,
                  AnimatedSwitcher(
                    duration: reduceMotion ? Duration.zero : _exitDuration,
                    switchInCurve: Easing.emphasizedDecelerate,
                    switchOutCurve: _exitCurve,
                    transitionBuilder: (child, animation) => FadeTransition(
                      opacity: animation,
                      child: ScaleTransition(scale: animation, child: child),
                    ),
                    child: count > 1
                        ? Padding(
                            key: ValueKey(count),
                            padding: const EdgeInsetsDirectional.only(start: 4),
                            child: Text(
                              count.toString(),
                              style: TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w500,
                                color: foreground,
                              ),
                            ),
                          )
                        : const SizedBox.shrink(),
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

/// Height of one reaction chip.
const double reactionChipHeight = 28;

/// How far a reaction chip reaches up over the bubble's bottom edge.
const double reactionChipOverlap = 8;

/// The room reaction chips keep from the next bubble of the same run: the
/// chips hang over the gap to it only when its bubble stays further than
/// this from them sideways (see [BubbleWithReactions.below]).
const double reactionChipClearance = 4;

/// Lays a message bubble out with its reaction chips hanging off the
/// bubble's bottom corner: the chips overlap the bubble by
/// [reactionChipOverlap] and the rest of their height is added below the
/// bubble, so they never cover the next message (in a run, the row may
/// leave that space out when the next bubble stays clear of the chips, see
/// [below]).
///
/// With [reactionsAtEnd] the chips line up with the bubble's right edge,
/// otherwise with its left edge. Chips wider than the bubble start at the
/// bubble's edge and run past its other side, and the bubble keeps its own
/// alignment: left for another sender's message, right for the user's own.
///
/// The row opens when [reactions] turns non-null and closes when it turns
/// null: the space under the bubble grows or shrinks, revealed from the
/// top, while the chips scale and fade in or out. The chips of a row that
/// opens are new to its chip list too, which shows what it is first built
/// with at once, so the row grows them in itself. A row present when this
/// widget is first built shows at once, so opening a chat or scrolling a
/// message into view does not animate it. The bubble keeps the same place
/// in the tree either way, so it is never rebuilt from scratch when
/// reactions come or go.
///
/// [assist] is the row of data detector assist chips (two rows in a chat
/// too narrow for both chips side by side, see DetectionChips), which
/// hangs [assistGap] under the bubble on the bubble's own side, the corner
/// the reaction chips leave free. When the bubble is too narrow for both
/// side by side, it drops to its own line [assistGap] under the reaction
/// chips.
/// It opens and closes the way the reaction row does.
///
/// [extents] is told, on every layout, how far everything under the bubble
/// reaches below the bubble's bottom edge (the chips and the assist row, as
/// they open and close) and how much room each side of the bubble leaves
/// beside them. A sibling that should stand on the bubble's bottom edge
/// rather than on the bottom of this widget lifts itself by that with
/// [RaisedByOverhang], and the status line under the bubble tucks in beside
/// the chips with [StatusLineBesideChips].
///
/// In a timeline, [eventId] names the bubble's message, whose bubble width
/// the row above reads once the bubble has [entered], and [below] names the
/// next message of the same run when nothing but the chips sits between the
/// two bubbles. The chips then hang over the gap to that bubble, as at the
/// end of a run, unless its bubble reaches under them (with
/// [reactionChipClearance] to spare): the space under this bubble is
/// released from the row's height ([BubbleExtents.release], applied by
/// [ReleasedOverhang]) and the next row passes taps on the hanging part of
/// the chips on to them. A release that changes once the row is on screen,
/// as when a message comes in under it, eases in or out.
class BubbleWithReactions extends StatefulWidget {
  final Widget bubble;
  final Widget? reactions;
  final bool reactionsAtEnd;
  final Widget? assist;
  final BubbleExtents? extents;
  final String? eventId;
  final String? below;
  final ValueListenable<bool>? entered;

  const BubbleWithReactions({
    required this.bubble,
    required this.reactions,
    required this.reactionsAtEnd,
    this.assist,
    this.extents,
    this.eventId,
    this.below,
    this.entered,
    super.key,
  });

  /// Space between the bubble, or the reaction chips, and the assist row.
  static const double assistGap = 4;

  @override
  State<BubbleWithReactions> createState() => _BubbleWithReactionsState();
}

class _BubbleWithReactionsState extends State<BubbleWithReactions>
    with TickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: _enterDuration,
    reverseDuration: _exitDuration,
    value: widget.reactions == null ? 0 : 1,
  )..addStatusListener(_onStatus);

  late final CurvedAnimation _reveal = CurvedAnimation(
    parent: _controller,
    curve: Curves.easeInOutCubicEmphasized,
    reverseCurve: _exitCurve,
  );

  /// Scales and fades the chips with the same curves a chip added to an
  /// open row uses.
  late final CurvedAnimation _grow = CurvedAnimation(
    parent: _controller,
    curve: Easing.emphasizedDecelerate,
    reverseCurve: _exitCurve,
  );

  late final AnimationController _assistController = AnimationController(
    vsync: this,
    duration: _enterDuration,
    reverseDuration: _exitDuration,
    value: widget.assist == null ? 0 : 1,
  )..addStatusListener(_onAssistStatus);

  late final CurvedAnimation _assistReveal = CurvedAnimation(
    parent: _assistController,
    curve: Curves.easeInOutCubicEmphasized,
    reverseCurve: _exitCurve,
  );

  /// How much of the chips' overhang is released from the row's height,
  /// from 0 to 1 (see [BubbleWithReactions.below]).
  late final AnimationController _release = AnimationController(
    vsync: this,
    duration: _enterDuration,
    reverseDuration: _enterDuration,
  );

  /// The release the last layout asked for.
  bool? _releaseTarget;

  /// Called after a layout asked for [target]: puts [_release] there at once
  /// when [instant], as for a row that shows for the first time (the layout
  /// has applied it already), otherwise eases it there.
  void _onReleaseTarget(bool target, bool instant) {
    final value = target ? 1.0 : 0.0;
    if (instant || _reduceMotion) {
      _releaseTarget = target;
      if (_release.value != value) _release.value = value;
      return;
    }
    if (target == _releaseTarget) return;
    _releaseTarget = target;
    _release.animateTo(value, curve: Curves.easeInOutCubicEmphasized);
  }

  /// The chips on screen, kept while the row closes.
  late Widget? _reactions = widget.reactions;

  /// The assist row on screen, kept while it closes.
  late Widget? _assist = widget.assist;

  /// Read from the last build; didUpdateWidget runs before the next one.
  bool _reduceMotion = false;

  void _onStatus(AnimationStatus status) {
    if (status.isDismissed && widget.reactions == null && mounted) {
      setState(() => _reactions = null);
    }
  }

  void _onAssistStatus(AnimationStatus status) {
    if (status.isDismissed && widget.assist == null && mounted) {
      setState(() => _assist = null);
    }
  }

  @override
  void didUpdateWidget(covariant BubbleWithReactions oldWidget) {
    super.didUpdateWidget(oldWidget);
    final reactions = widget.reactions;
    if (reactions != null) {
      _reactions = reactions;
      if (_reduceMotion) {
        _controller.value = 1;
      } else {
        _controller.forward();
      }
    } else if (oldWidget.reactions != null) {
      if (_reduceMotion) {
        _controller.value = 0;
        _reactions = null;
      } else {
        _controller.reverse();
      }
    }
    final assist = widget.assist;
    if (assist != null) {
      _assist = assist;
      if (_reduceMotion) {
        _assistController.value = 1;
      } else {
        _assistController.forward();
      }
    } else if (oldWidget.assist != null) {
      if (_reduceMotion) {
        _assistController.value = 0;
        _assist = null;
      } else {
        _assistController.reverse();
      }
    }
  }

  @override
  void dispose() {
    _release.dispose();
    _reveal.dispose();
    _grow.dispose();
    _controller.dispose();
    _assistReveal.dispose();
    _assistController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    _reduceMotion = MediaQuery.disableAnimationsOf(context);
    final reactions = _reactions;
    final assist = _assist;
    return _BubbleWithReactionsLayout(
      reactionsAtEnd: widget.reactionsAtEnd,
      reveal: _reveal,
      assistReveal: _assistReveal,
      extents: widget.extents,
      eventId: widget.eventId,
      below: widget.below,
      entered: widget.entered,
      release: _release,
      onReleaseTarget: _onReleaseTarget,
      children: [
        widget.bubble,
        reactions == null
            ? const SizedBox.shrink()
            : ScaleTransition(
                scale: _grow,
                child: FadeTransition(opacity: _grow, child: reactions),
              ),
        assist == null
            ? const SizedBox.shrink()
            : FadeTransition(opacity: _assistReveal, child: assist),
      ],
    );
  }
}

class _BubbleWithReactionsLayout extends MultiChildRenderObjectWidget {
  final bool reactionsAtEnd;
  final Animation<double> reveal;
  final Animation<double> assistReveal;
  final BubbleExtents? extents;
  final String? eventId;
  final String? below;
  final ValueListenable<bool>? entered;
  final Animation<double> release;
  final void Function(bool target, bool instant) onReleaseTarget;

  const _BubbleWithReactionsLayout({
    required this.reactionsAtEnd,
    required this.reveal,
    required this.assistReveal,
    required this.extents,
    required this.eventId,
    required this.below,
    required this.entered,
    required this.release,
    required this.onReleaseTarget,
    required super.children,
  });

  @override
  RenderObject createRenderObject(BuildContext context) =>
      _RenderBubbleWithReactions(
          reactionsAtEnd,
          reveal,
          assistReveal,
          extents,
          release,
        )
        ..eventId = eventId
        ..below = below
        ..entered = entered
        ..onReleaseTarget = onReleaseTarget;

  @override
  void updateRenderObject(
    BuildContext context,
    _RenderBubbleWithReactions renderObject,
  ) => renderObject
    ..reactionsAtEnd = reactionsAtEnd
    ..reveal = reveal
    ..assistReveal = assistReveal
    ..extents = extents
    ..eventId = eventId
    ..below = below
    ..entered = entered
    ..release = release
    ..onReleaseTarget = onReleaseTarget;
}

class _BubbleWithReactionsParentData
    extends ContainerBoxParentData<RenderBox> {}

class _RenderBubbleWithReactions extends RenderBox
    with
        ContainerRenderObjectMixin<RenderBox, _BubbleWithReactionsParentData>,
        RenderBoxContainerDefaultsMixin<
          RenderBox,
          _BubbleWithReactionsParentData
        > {
  _RenderBubbleWithReactions(
    this._reactionsAtEnd,
    this._reveal,
    this._assistReveal,
    this.extents,
    this._release,
  );

  /// Receives what the layout leaves around the bubble.
  BubbleExtents? extents;

  /// See [BubbleWithReactions.eventId].
  String? _eventId;
  set eventId(String? value) {
    if (value == _eventId) return;
    _eventId = value;
    markNeedsLayout();
  }

  /// See [BubbleWithReactions.below].
  String? _below;
  set below(String? value) {
    if (value == _below) return;
    if (_neighbors != null) {
      _neighbors!.unwatch(_below, this);
      _neighbors!.hang(_below, null);
    }
    _below = value;
    _laidOutBeside = false;
    _requestedTarget = null;
    markNeedsLayout();
  }

  /// Whether the bubble has come in, so its width is the one it keeps.
  ValueListenable<bool>? _entered;
  set entered(ValueListenable<bool>? value) {
    if (value == _entered) return;
    if (attached) {
      _entered?.removeListener(markNeedsLayout);
      value?.addListener(markNeedsLayout);
    }
    _entered = value;
    markNeedsLayout();
  }

  /// How much of the overhang is released, from 0 to 1.
  Animation<double> _release;
  set release(Animation<double> value) {
    if (value == _release) return;
    if (attached) {
      _release.removeListener(markNeedsLayout);
      value.addListener(markNeedsLayout);
    }
    _release = value;
    markNeedsLayout();
  }

  /// Tells the widget's state the release the layout wants.
  void Function(bool target, bool instant)? onReleaseTarget;

  /// The timeline's rows, found on the first layout after attaching.
  _RunNeighbors? _neighbors;

  /// Whether a layout has decided the release for the current [_below];
  /// until it has, the decision is applied at once.
  bool _laidOutBeside = false;

  /// A release applied at once, until [_release] has caught up with it:
  /// layout must not move the animation, so the state is told after the
  /// frame.
  double? _pendingRelease;

  /// The release last asked of the state.
  bool? _requestedTarget;

  /// Whether a layout is already asked for after the bubble below changed.
  bool _relayoutScheduled = false;

  /// The bubble below changed width: lays this row out again after the
  /// frame, as it cannot be marked during the layout that told it.
  void _belowChanged() {
    if (_relayoutScheduled) return;
    _relayoutScheduled = true;
    SchedulerBinding.instance.addPostFrameCallback((_) {
      _relayoutScheduled = false;
      if (attached) markNeedsLayout();
    });
    SchedulerBinding.instance.ensureVisualUpdate();
  }

  /// Hit tests the chips at [position] of [from], a row they hang over.
  bool hitTestHanging(
    BoxHitTestResult result, {
    required RenderBox from,
    required Offset position,
  }) {
    if (!attached || !from.attached || childCount < 3) return false;
    final chips = _reactions;
    if (chips.size.isEmpty) return false;
    final toChips = Matrix4.tryInvert(chips.getTransformTo(from));
    if (toChips == null) return false;
    final local = MatrixUtils.transformPoint(toChips, position);
    if (!chips.size.contains(local)) return false;
    return result.addWithRawTransform(
      transform: toChips,
      position: position,
      hitTest: (result, position) => chips.hitTest(result, position: position),
    );
  }

  bool _reactionsAtEnd;
  set reactionsAtEnd(bool value) {
    if (value == _reactionsAtEnd) return;
    _reactionsAtEnd = value;
    markNeedsLayout();
  }

  /// How much of the space the chips add under the bubble is open, from 0
  /// to 1. Below 1 the chips are clipped to the row's bottom edge.
  Animation<double> _reveal;
  set reveal(Animation<double> value) {
    if (value == _reveal) return;
    if (attached) {
      _reveal.removeListener(markNeedsLayout);
      value.addListener(markNeedsLayout);
    }
    _reveal = value;
    markNeedsLayout();
  }

  /// How much of the space the assist row adds is open, from 0 to 1.
  Animation<double> _assistReveal;
  set assistReveal(Animation<double> value) {
    if (value == _assistReveal) return;
    if (attached) {
      _assistReveal.removeListener(markNeedsLayout);
      value.addListener(markNeedsLayout);
    }
    _assistReveal = value;
    markNeedsLayout();
  }

  final _clipLayer = LayerHandle<ClipRectLayer>();

  @override
  void attach(PipelineOwner owner) {
    super.attach(owner);
    _reveal.addListener(markNeedsLayout);
    _assistReveal.addListener(markNeedsLayout);
    _release.addListener(markNeedsLayout);
    _entered?.addListener(markNeedsLayout);
  }

  @override
  void detach() {
    _reveal.removeListener(markNeedsLayout);
    _assistReveal.removeListener(markNeedsLayout);
    _release.removeListener(markNeedsLayout);
    _entered?.removeListener(markNeedsLayout);
    _neighbors?.unwatch(_below, this);
    _neighbors?.hang(_below, null);
    _neighbors = null;
    _laidOutBeside = false;
    _requestedTarget = null;
    _pendingRelease = null;
    super.detach();
  }

  @override
  void dispose() {
    _clipLayer.layer = null;
    super.dispose();
  }

  @override
  void setupParentData(RenderBox child) {
    if (child.parentData is! _BubbleWithReactionsParentData) {
      child.parentData = _BubbleWithReactionsParentData();
    }
  }

  RenderBox get _bubble => firstChild!;
  RenderBox get _reactions => childAfter(_bubble)!;
  RenderBox get _assist => lastChild!;

  /// Where the assist row's top edge goes, and whether it shares the band
  /// under the bubble with the reaction chips.
  static (double top, bool beside) _assistPlace(
    Size bubble,
    Size reactions,
    Size assist,
  ) {
    const gap = BubbleWithReactions.assistGap;
    if (reactions.height <= 0) return (bubble.height + gap, false);
    final beside = assist.width + 2 * gap + reactions.width <= bubble.width;
    if (beside) return (bubble.height + gap, true);
    final overlap = min(reactionChipOverlap, bubble.height);
    return (bubble.height - overlap + reactions.height + gap, false);
  }

  double _height(Size bubble, Size reactions, Size assist) {
    final overlap = min(reactionChipOverlap, bubble.height);
    final withReactions =
        bubble.height +
        max(0.0, reactions.height - overlap) * _reveal.value.clamp(0.0, 1.0);
    if (assist.height <= 0) return withReactions;
    final (top, _) = _assistPlace(bubble, reactions, assist);
    final assistBottom = top + assist.height;
    return withReactions +
        max(0.0, assistBottom - withReactions) *
            _assistReveal.value.clamp(0.0, 1.0);
  }

  @override
  double computeMinIntrinsicWidth(double height) => max(
    _bubble.getMinIntrinsicWidth(height),
    max(
      _reactions.getMinIntrinsicWidth(double.infinity),
      _assist.getMinIntrinsicWidth(double.infinity),
    ),
  );

  @override
  double computeMaxIntrinsicWidth(double height) => max(
    _bubble.getMaxIntrinsicWidth(height),
    max(
      _reactions.getMaxIntrinsicWidth(double.infinity),
      _assist.getMaxIntrinsicWidth(double.infinity),
    ),
  );

  @override
  double computeMinIntrinsicHeight(double width) => _height(
    Size(width, _bubble.getMinIntrinsicHeight(width)),
    Size(0, _reactions.getMinIntrinsicHeight(width)),
    Size(0, _assist.getMinIntrinsicHeight(width)),
  );

  @override
  double computeMaxIntrinsicHeight(double width) => _height(
    Size(width, _bubble.getMaxIntrinsicHeight(width)),
    Size(0, _reactions.getMaxIntrinsicHeight(width)),
    Size(0, _assist.getMaxIntrinsicHeight(width)),
  );

  @override
  void performLayout() {
    final bubble = _bubble;
    final reactions = _reactions;
    final assist = _assist;
    final loose = constraints.loosen();
    bubble.layout(loose, parentUsesSize: true);
    reactions.layout(
      BoxConstraints(maxWidth: constraints.maxWidth),
      parentUsesSize: true,
    );
    assist.layout(
      BoxConstraints(maxWidth: constraints.maxWidth),
      parentUsesSize: true,
    );
    final double width = max(
      bubble.size.width,
      max(reactions.size.width, assist.size.width),
    );
    final overlap = min(reactionChipOverlap, bubble.size.height);
    size = constraints.constrain(
      Size(width, _height(bubble.size, reactions.size, assist.size)),
    );

    // The bubble keeps the side it would have without reactions: another
    // sender's (chips at the end) on the left, the user's own on the right.
    final bubbleX = _reactionsAtEnd ? 0.0 : size.width - bubble.size.width;
    final reactionsX = _reactionsAtEnd
        ? max(0.0, bubbleX + bubble.size.width - reactions.size.width)
        : min(bubbleX, size.width - reactions.size.width);
    // The assist row takes the bubble's own side, the corner the reaction
    // chips leave free.
    final assistX = _reactionsAtEnd
        ? bubbleX
        : max(0.0, bubbleX + bubble.size.width - assist.size.width);
    (bubble.parentData! as _BubbleWithReactionsParentData).offset = Offset(
      bubbleX,
      0,
    );
    (reactions.parentData! as _BubbleWithReactionsParentData).offset = Offset(
      reactionsX,
      bubble.size.height - overlap,
    );
    (assist.parentData! as _BubbleWithReactionsParentData).offset = Offset(
      assistX,
      _assistPlace(bubble.size, reactions.size, assist.size).$1,
    );
    // The room beside the items under the bubble, measured from the box's
    // start and end edges, which the bubble is flush with on its own side.
    var startClear = double.infinity;
    var endClear = double.infinity;
    for (final item in [reactions, assist]) {
      if (item.size.isEmpty) continue;
      final x = (item.parentData! as _BubbleWithReactionsParentData).offset.dx;
      startClear = min(startClear, x);
      endClear = min(endClear, size.width - (x + item.size.width));
    }
    final overhang = size.height - bubble.size.height;
    final release = _releaseFor(
      bubble,
      reactions,
      assist,
      reactionsX,
      overhang,
    );
    extents?.set(
      overhang: overhang,
      startClear: startClear,
      endClear: endClear,
      release: release,
    );
  }

  /// How much of [overhang] the row may leave out of its height: none unless
  /// the chips are all that hangs under the bubble and the bubble below
  /// stays clear of them sideways. Also tells the timeline this bubble's
  /// width and which chips hang over the row below.
  double _releaseFor(
    RenderBox bubble,
    RenderBox reactions,
    RenderBox assist,
    double reactionsX,
    double overhang,
  ) {
    final neighbors = _neighbors ??= _RunNeighbors.near(this);
    if (neighbors == null) return 0;
    final eventId = _eventId;
    if (eventId != null && (_entered?.value ?? true)) {
      neighbors.publish(eventId, constraints.maxWidth, bubble.size.width);
    }
    final below = _below;
    if (below == null) return 0;
    neighbors.watch(below, this);
    var released = 0.0;
    if (!reactions.size.isEmpty && assist.size.isEmpty) {
      final lower = neighbors.widthOf(below, constraints.maxWidth);
      // Both bubbles stand on the same edge of the row: the left one for
      // another sender's messages, the right one for the user's own.
      final chipsFromEdge = _reactionsAtEnd
          ? reactionsX
          : size.width - reactionsX - reactions.size.width;
      final target =
          lower != null && lower + reactionChipClearance <= chipsFromEdge;
      final instant = !_laidOutBeside || overhang < 0.5;
      final value = target ? 1.0 : 0.0;
      if (instant) {
        _pendingRelease = value;
      } else if (target != _requestedTarget) {
        _pendingRelease = null;
      } else if (_pendingRelease == _release.value) {
        _pendingRelease = null;
      }
      if (target != _requestedTarget) {
        _requestedTarget = target;
        SchedulerBinding.instance.addPostFrameCallback((_) {
          if (attached) onReleaseTarget?.call(target, instant);
        });
      }
      _laidOutBeside = true;
      released = overhang * (_pendingRelease ?? _release.value);
    }
    neighbors.hang(below, released > 0 ? this : null);
    return released;
  }

  @override
  double? computeDistanceToActualBaseline(TextBaseline baseline) =>
      defaultComputeDistanceToFirstActualBaseline(baseline);

  @override
  void paint(PaintingContext context, Offset offset) {
    var bottom = 0.0;
    for (final child in [_reactions, _assist]) {
      bottom = max(
        bottom,
        (child.parentData! as _BubbleWithReactionsParentData).offset.dy +
            child.size.height,
      );
    }
    if (bottom <= size.height) {
      _clipLayer.layer = null;
      defaultPaint(context, offset);
      return;
    }
    _clipLayer.layer = context.pushClipRect(
      needsCompositing,
      offset,
      Offset.zero & size,
      defaultPaint,
      oldLayer: _clipLayer.layer,
    );
  }

  @override
  bool hitTestChildren(BoxHitTestResult result, {required Offset position}) =>
      defaultHitTestChildren(result, position: position);
}

/// [child] lifted by the overhang [extents] reports, so that a sibling of a
/// [BubbleWithReactions] in a bottom-aligned row stands on the bubble's
/// bottom edge instead of on the bottom of the chips under it. The lift is a
/// paint offset: layout, and so the row's height, is the child's own.
class RaisedByOverhang extends SingleChildRenderObjectWidget {
  final BubbleExtents extents;

  const RaisedByOverhang({
    required this.extents,
    required super.child,
    super.key,
  });

  @override
  RenderObject createRenderObject(BuildContext context) =>
      _RenderRaisedByOverhang(extents);

  @override
  void updateRenderObject(BuildContext context, RenderObject renderObject) =>
      (renderObject as _RenderRaisedByOverhang).extents = extents;
}

class _RenderRaisedByOverhang extends RenderShiftedBox {
  _RenderRaisedByOverhang(this._extents) : super(null);

  BubbleExtents _extents;
  set extents(BubbleExtents value) {
    if (value == _extents) return;
    if (attached) {
      _extents.removeListener(_lift);
      value.addListener(_lift);
    }
    _extents = value;
    _lift();
  }

  @override
  void attach(PipelineOwner owner) {
    super.attach(owner);
    _extents.addListener(_lift);
  }

  @override
  void detach() {
    _extents.removeListener(_lift);
    super.detach();
  }

  /// Moves the child to where the overhang puts it; paint, hit testing and
  /// semantics all read the child's offset.
  void _lift() {
    final child = this.child;
    if (child == null) return;
    final data = child.parentData! as BoxParentData;
    final offset = Offset(0, -_extents.overhang);
    if (data.offset == offset) return;
    data.offset = offset;
    markNeedsPaint();
    markNeedsSemanticsUpdate();
  }

  @override
  void performLayout() {
    final child = this.child;
    if (child == null) {
      size = constraints.smallest;
      return;
    }
    child.layout(constraints, parentUsesSize: true);
    size = child.size;
    _lift();
  }

  /// The lifted child lies above this box's own bounds, so a hit is not
  /// limited to them. Put this widget outside any box that sizes the child,
  /// as those test their own bounds before their child.
  @override
  bool hitTest(BoxHitTestResult result, {required Offset position}) =>
      hitTestChildren(result, position: position);

  @override
  double? computeDistanceToActualBaseline(TextBaseline baseline) => null;
}

/// What the rows of one timeline tell each other about their bubbles: each
/// bubble's width, for the row above to tell whether its chips would reach
/// over it, and the chips that hang over a row, for that row to pass taps on
/// them to the chips. Kept per sliver, so two timelines showing the same
/// message do not mix, and dropped with it.
class _RunNeighbors {
  _RunNeighbors._();

  static final _bySliver = Expando<_RunNeighbors>();

  /// The neighbours of the timeline [object] is laid out in, or null outside
  /// a sliver.
  static _RunNeighbors? near(RenderObject object) {
    var parent = object.parent;
    while (parent != null && parent is! RenderSliver) {
      parent = parent.parent;
    }
    return parent == null ? null : _bySliver[parent] ??= _RunNeighbors._();
  }

  /// Bubble widths by event, with the width they were laid out within.
  final _widths = <String, (double maxWidth, double width)>{};
  final _watchers = <String, Set<_RenderBubbleWithReactions>>{};
  final _hanging = <String, _RenderBubbleWithReactions>{};

  double? widthOf(String eventId, double maxWidth) {
    final known = _widths[eventId];
    return known != null && known.$1 == maxWidth ? known.$2 : null;
  }

  void publish(String eventId, double maxWidth, double width) {
    if (_widths[eventId] == (maxWidth, width)) return;
    _widths[eventId] = (maxWidth, width);
    for (final row in [...?_watchers[eventId]]) {
      row._belowChanged();
    }
  }

  void watch(String eventId, _RenderBubbleWithReactions row) =>
      (_watchers[eventId] ??= {}).add(row);

  void unwatch(String? eventId, _RenderBubbleWithReactions row) {
    if (eventId == null) return;
    final rows = _watchers[eventId];
    rows?.remove(row);
    if (rows != null && rows.isEmpty) _watchers.remove(eventId);
  }

  /// Records that [row]'s chips hang over the row of [eventId], or that
  /// none do when [row] is null.
  void hang(String? eventId, _RenderBubbleWithReactions? row) {
    if (eventId == null) return;
    if (row == null) {
      _hanging.remove(eventId);
    } else {
      _hanging[eventId] = row;
    }
  }

  _RenderBubbleWithReactions? hangingOver(String eventId) => _hanging[eventId];
}

/// A timeline row, [child], that leaves out of its height the part of its
/// reaction chips' overhang its [BubbleWithReactions] releases
/// ([BubbleExtents.release]): the chips then hang over the gap to the next
/// row and are painted over it. The row also passes taps on the chips that
/// hang over it from the row above, [eventId] being its message, to those
/// chips. Put it outside every box that sizes the row, as those test their
/// own bounds before their child.
class ReleasedOverhang extends SingleChildRenderObjectWidget {
  final BubbleExtents extents;
  final String eventId;

  const ReleasedOverhang({
    required this.extents,
    required this.eventId,
    required super.child,
    super.key,
  });

  @override
  RenderObject createRenderObject(BuildContext context) =>
      _RenderReleasedOverhang(extents, eventId);

  @override
  void updateRenderObject(BuildContext context, RenderObject renderObject) =>
      (renderObject as _RenderReleasedOverhang)
        ..extents = extents
        ..eventId = eventId;
}

class _RenderReleasedOverhang extends RenderProxyBox {
  _RenderReleasedOverhang(this._extents, this.eventId);

  BubbleExtents _extents;
  set extents(BubbleExtents value) {
    if (value == _extents) return;
    _extents = value;
    markNeedsLayout();
  }

  String eventId;

  @override
  void performLayout() {
    final child = this.child;
    if (child == null) {
      size = constraints.smallest;
      return;
    }
    child.layout(constraints, parentUsesSize: true);
    size = constraints.constrain(
      Size(child.size.width, max(0.0, child.size.height - _extents.release)),
    );
  }

  @override
  bool hitTest(BoxHitTestResult result, {required Offset position}) {
    final above = _RunNeighbors.near(this)?.hangingOver(eventId);
    if (above != null &&
        above.hitTestHanging(result, from: this, position: position)) {
      return true;
    }
    return super.hitTest(result, position: position);
  }
}

/// What a [BubbleWithReactions] leaves around its bubble, as of its last
/// layout. It notifies only when a value changes.
class BubbleExtents extends ChangeNotifier {
  /// How far the chips and assist chips reach below the bubble's bottom edge.
  double get overhang => _overhang;
  double _overhang = 0;

  /// The free width between the box's start (left) edge and the nearest item
  /// under the bubble, infinite without items.
  double get startClear => _startClear;
  double _startClear = double.infinity;

  /// The same from the box's end (right) edge.
  double get endClear => _endClear;
  double _endClear = double.infinity;

  /// How much of [overhang] the row leaves out of its height, the chips
  /// hanging over the gap to the next bubble (see
  /// [BubbleWithReactions.below] and [ReleasedOverhang]).
  double get release => _release;
  double _release = 0;

  void set({
    required double overhang,
    required double startClear,
    required double endClear,
    double release = 0,
  }) {
    if (overhang == _overhang &&
        startClear == _startClear &&
        endClear == _endClear &&
        release == _release) {
      return;
    }
    _overhang = overhang;
    _startClear = startClear;
    _endClear = endClear;
    _release = release;
    notifyListeners();
  }
}

/// A message's bubble row with its status line under it, [line], kept in its
/// place 4dp under the bubble whatever hangs under the bubble's other corner:
/// when the line's width and [gap] fit in the room [extents] leaves on its
/// side, the line sits beside the chips, and what they overhang the bubble
/// by is shared space instead of pushing the line down. Otherwise it stays
/// under them. The line is on the bubble's end (right) side for [atEnd],
/// the start side otherwise. [edgeInset] is the part of the [line]'s width
/// that lies before the bubble's edge, such as the room of the sender's
/// avatar. The line must be as narrow as its content.
///
/// [bubble] holds the [BubbleWithReactions] that fills [extents]; both are
/// laid out here, in that order, so the line is placed against what the
/// chips took on the same pass.
///
/// [onBelowChanged] runs in layout when what the row has under the bubble
/// itself (the chips, the assist chips, the line) changes height, though not
/// at the row's first layout.
class BubbleAndStatusLine extends MultiChildRenderObjectWidget {
  final BubbleExtents extents;
  final bool atEnd;
  final double edgeInset;
  final VoidCallback? onBelowChanged;

  /// The least space between the line and the chips beside it.
  static const double gap = 8;

  BubbleAndStatusLine({
    required this.extents,
    required this.atEnd,
    required this.edgeInset,
    this.onBelowChanged,
    required Widget bubble,
    required Widget line,
    super.key,
  }) : super(children: [bubble, line]);

  @override
  RenderObject createRenderObject(BuildContext context) =>
      _RenderBubbleAndStatusLine(extents, atEnd, edgeInset, onBelowChanged);

  @override
  void updateRenderObject(BuildContext context, RenderObject renderObject) =>
      (renderObject as _RenderBubbleAndStatusLine)
        ..extents = extents
        ..atEnd = atEnd
        ..edgeInset = edgeInset
        ..onBelowChanged = onBelowChanged;
}

class _BubbleAndStatusLineParentData
    extends ContainerBoxParentData<RenderBox> {}

class _RenderBubbleAndStatusLine extends RenderBox
    with
        ContainerRenderObjectMixin<RenderBox, _BubbleAndStatusLineParentData>,
        RenderBoxContainerDefaultsMixin<
          RenderBox,
          _BubbleAndStatusLineParentData
        > {
  _RenderBubbleAndStatusLine(
    this._extents,
    this._atEnd,
    this._edgeInset,
    this.onBelowChanged,
  );

  VoidCallback? onBelowChanged;

  /// The height under the bubble itself as of the last layout.
  double? _below;

  BubbleExtents _extents;
  set extents(BubbleExtents value) {
    if (value == _extents) return;
    _extents = value;
    markNeedsLayout();
  }

  bool _atEnd;
  set atEnd(bool value) {
    if (value == _atEnd) return;
    _atEnd = value;
    markNeedsLayout();
  }

  double _edgeInset;
  set edgeInset(double value) {
    if (value == _edgeInset) return;
    _edgeInset = value;
    markNeedsLayout();
  }

  @override
  void setupParentData(RenderBox child) {
    if (child.parentData is! _BubbleAndStatusLineParentData) {
      child.parentData = _BubbleAndStatusLineParentData();
    }
  }

  RenderBox get _bubble => firstChild!;
  RenderBox get _line => lastChild!;

  @override
  double computeMinIntrinsicWidth(double height) => max(
    _bubble.getMinIntrinsicWidth(height),
    _line.getMinIntrinsicWidth(height),
  );

  @override
  double computeMaxIntrinsicWidth(double height) => max(
    _bubble.getMaxIntrinsicWidth(height),
    _line.getMaxIntrinsicWidth(height),
  );

  @override
  double computeMinIntrinsicHeight(double width) =>
      _bubble.getMinIntrinsicHeight(width) + _line.getMinIntrinsicHeight(width);

  @override
  double computeMaxIntrinsicHeight(double width) =>
      _bubble.getMaxIntrinsicHeight(width) + _line.getMaxIntrinsicHeight(width);

  @override
  double? computeDistanceToActualBaseline(TextBaseline baseline) =>
      defaultComputeDistanceToFirstActualBaseline(baseline);

  @override
  Size computeDryLayout(BoxConstraints constraints) {
    final loose = BoxConstraints(maxWidth: constraints.maxWidth);
    final bubble = _bubble.getDryLayout(loose);
    final line = _line.getDryLayout(loose);
    return constraints.constrain(
      Size(max(bubble.width, line.width), bubble.height + line.height),
    );
  }

  @override
  void performLayout() {
    final loose = BoxConstraints(maxWidth: constraints.maxWidth);
    final bubble = _bubble..layout(loose, parentUsesSize: true);
    // The bubble's layout has just told [_extents] what hangs under it.
    final line = _line..layout(loose, parentUsesSize: true);
    final width = max(bubble.size.width, line.size.width);
    final reach = line.size.width - (_atEnd ? 0 : _edgeInset);
    final clear = _atEnd ? _extents.endClear : _extents.startClear;
    // With room beside the chips the line starts 4dp under the bubble
    // itself, in the space the chips overhang it by.
    final beside =
        line.size.height > 0 && reach + BubbleAndStatusLine.gap <= clear;
    final top = bubble.size.height - (beside ? _extents.overhang : 0);
    (bubble.parentData! as _BubbleAndStatusLineParentData).offset = Offset.zero;
    (line.parentData! as _BubbleAndStatusLineParentData).offset = Offset(
      _atEnd ? width - line.size.width : 0,
      top,
    );
    size = constraints.constrain(
      Size(width, max(bubble.size.height, top + line.size.height)),
    );
    final below = size.height - (bubble.size.height - _extents.overhang);
    final before = _below;
    _below = below;
    if (before != null && (before - below).abs() > 0.01) onBelowChanged?.call();
  }

  @override
  void paint(PaintingContext context, Offset offset) =>
      defaultPaint(context, offset);

  @override
  bool hitTestChildren(BoxHitTestResult result, {required Offset position}) =>
      defaultHitTestChildren(result, position: position);
}

/// Sent up from a message row when what it has under its bubble changes
/// height: reaction chips, assist chips or the status line opening or
/// closing. It goes out during layout, so a listener only notes it.
class BelowBubbleChanged extends Notification {
  const BelowBubbleChanged();
}
