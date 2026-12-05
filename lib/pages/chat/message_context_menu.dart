// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:ui' as ui;

import 'package:fluffychat/config/app_config.dart';
import 'package:fluffychat/config/themes.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pages/chat/chat.dart';
import 'package:fluffychat/pages/chat/events/liftable_bubble.dart';
import 'package:fluffychat/pages/chat/message_menu_layout.dart';
import 'package:fluffychat/pages/chat/reaction_emoji_popover.dart';
import 'package:fluffychat/utils/edited_mark.dart';
import 'package:fluffychat/utils/failed_send.dart';
import 'package:fluffychat/utils/feedback_cues.dart';
import 'package:fluffychat/utils/link_preview.dart';
import 'package:fluffychat/utils/matrix_sdk_extensions/event_extension.dart';
import 'package:fluffychat/utils/merged_contacts/send_router.dart';
import 'package:fluffychat/utils/message_effects.dart';
import 'package:fluffychat/utils/ordered_send.dart';
import 'package:fluffychat/utils/room_features.dart';
import 'package:fluffychat/widgets/menu_row.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:matrix/matrix.dart';

enum _MessageAction {
  reply,
  thread,
  edit,
  copy,
  copyLink,
  forward,
  pin,
  download,
  delete,
  deleteForMe,
  info,
  report,
  block,
  resendViaFallback,
  replayEffect,
  editHistory,
  select,
  cancelSending,
  retry,
  discardUnsent,
}

/// A quick reaction picked from the pill above the bubble.
class _React {
  final String emoji;
  const _React(this.emoji);
}

/// The button at the end of the reaction pill, which picks any emoji in a
/// popover opened at [position], where the button was.
class _PickReaction {
  final Offset position;
  const _PickReaction(this.position);
}

/// Shows the actions for [event] the way iMessage shows its tapback menu,
/// as a right click or a long press on the message's [bubble] opens it, or
/// Shift+F10 or the Menu key on its focused row ([byKeyboard], which puts
/// focus on the first action for the arrow keys to move on from): the rest
/// of the window dims, the bubble is lifted over it, the quick reactions
/// sit in a pill above it and the actions in a card below it. The bubble
/// slides, and a tall one shrinks, for all three to fit in the chat pane
/// (see [MessageMenuLayout]). A tap beside them, Escape or Back puts the
/// bubble back.
///
/// Each action is the one the selection app bar runs, pointed at this
/// message alone ([ChatController.openMenuFor]): nothing is selected, and a
/// selection made before stays as it is. Replying and editing end it, as
/// they need the composer that selection mode hides. Select, the last
/// action, checks the message, which starts selection mode.
///
/// What the bridge of the message's room does not support, as its
/// `com.beeper.room_features` says when the menu opens (see
/// [RoomFeatures]), is left out: Reply, Reply in thread, Edit and Undo
/// send (Remove on someone else's message) rows, and the reactions it does
/// not take. Where the network deletes a message only for the user, Delete
/// stands in for Undo send. A plain Matrix room offers them all, and no
/// Delete.
///
/// The user's own message that the server has not accepted yet (it has no
/// server event ID: queued, sending or failed) has a short menu, with no
/// reactions and nothing that needs the server's event: queued or sending,
/// Cancel sending where its room's send queue runs it ([cancelSending]) and
/// Copy; failed, Try again, which gives it a new place at the end of the
/// room's send queue ([FailedSend.retry]), Copy, and Delete, which discards
/// it from this device and sends nothing.
/// Once the server accepts it the full menu returns.
Future<void> showMessageContextMenu(
  ChatController controller,
  Event event,
  LiftableBubbleState bubble, {
  bool byKeyboard = false,
}) async {
  if (event.redacted || controller.messageMenuOpen) return;
  final context = controller.context;
  final l10n = L10n.of(context);
  // Reacting to and replying to this message happen in its own room, which
  // in a merged contact's chat need not be the room the composer sends to.
  final room = controller.roomForEvent(event, SendAction.reaction);
  controller.openMenuFor(event);
  controller.setMessageMenuOpen(true);
  // The menu draws the bubble as it was last painted: let the frame under
  // way finish painting it.
  await SchedulerBinding.instance.endOfFrame;
  if (!context.mounted) return;

  final timeline = controller.timeline;
  final sentReactions = timeline == null
      ? <String>{}
      : event
            .aggregatedEvents(timeline, RelationshipTypes.reaction)
            .where((e) => e.senderId == room.client.userID)
            .map(
              (e) => e.content
                  .tryGetMap<String, Object?>('m.relates_to')
                  ?.tryGet<String>('key'),
            )
            .whereType<String>()
            .toSet();

  final canSend = room.canSendDefaultMessages;
  final features = RoomFeatures.of(room);
  final fallbackNetwork = controller.fallbackNetworkName(event);
  final selected = controller.selectedEvents.any(
    (e) => e.eventId == event.eventId,
  );
  // The link in the message's own text, which shows as a card and is left
  // out of the text beside it (see [textBesideCard]), so it gets a copy of
  // its own.
  final shown = timeline == null ? event : event.getDisplayEvent(timeline);
  final link =
      shown.type == EventTypes.Message &&
          const {
            MessageTypes.Text,
            MessageTypes.Notice,
            MessageTypes.Emote,
          }.contains(shown.messageType)
      ? firstLinkMatchIn(ownTextOf(shown))
      : null;

  PopupMenuItem<Object> item(
    _MessageAction value,
    IconData icon,
    String label, {
    bool destructive = false,
  }) => menuRow<Object>(
    value: value,
    icon: icon,
    label: label,
    destructive: destructive,
  );

  // A message the server has not accepted yet has no event to reply to,
  // react to, forward or look into: its menu copies it, calls it back, or
  // when it failed sends it again or discards it.
  final unsent =
      !event.status.isSent && event.senderId == event.room.client.userID;
  final failed = unsent && event.status.isError;
  final picked = await _showLiftedMenu(
    context,
    bubble,
    focusFirst: byKeyboard,
    pill: unsent
        ? null
        : canSend && features.allowsReactions
        ? _ReactionPill(
            sent: sentReactions,
            emoji: features.quickReactions(AppConfig.defaultReactions),
            pickAny: features.allowsAnyReaction,
          )
        : null,
    items: unsent
        ? [
            if (failed)
              item(_MessageAction.retry, Icons.refresh, l10n.tryAgain)
            else if (canCancelSending(event))
              item(
                _MessageAction.cancelSending,
                Icons.cancel_outlined,
                l10n.cancelSending,
                destructive: true,
              ),
            item(
              _MessageAction.copy,
              Icons.copy_outlined,
              l10n.copyToClipboard,
            ),
            if (failed)
              item(
                _MessageAction.discardUnsent,
                Icons.delete_outlined,
                l10n.delete,
                destructive: true,
              ),
          ]
        : [
            if (canSend && features.allowsReply)
              item(_MessageAction.reply, Icons.reply_outlined, l10n.reply),
            if (canSend &&
                controller.activeThreadId == null &&
                features.allowsThread)
              item(
                _MessageAction.thread,
                Icons.message_outlined,
                l10n.replyInThread,
              ),
            if (controller.canEditSelectedEvents)
              item(_MessageAction.edit, Icons.edit_outlined, l10n.edit),
            item(
              _MessageAction.copy,
              Icons.copy_outlined,
              l10n.copyToClipboard,
            ),
            if (link != null)
              item(_MessageAction.copyLink, Icons.link, l10n.copyLink),
            item(_MessageAction.forward, Icons.forward_outlined, l10n.forward),
            if (controller.canPinSelectedEvents)
              item(
                _MessageAction.pin,
                Icons.push_pin_outlined,
                l10n.pinMessage,
              ),
            if (controller.canSaveSelectedEvent)
              item(
                _MessageAction.download,
                Icons.download_outlined,
                l10n.saveAttachment,
              ),
            if (controller.canRedactSelectedEvents)
              item(
                _MessageAction.delete,
                Icons.delete_outlined,
                controller.redactLabel(l10n),
                destructive: true,
              ),
            if (controller.canDeleteSelectedEventsForMe)
              item(
                _MessageAction.deleteForMe,
                Icons.delete_outlined,
                l10n.deleteForMe,
                destructive: true,
              ),
            if (fallbackNetwork != null)
              item(
                _MessageAction.resendViaFallback,
                Icons.alt_route_outlined,
                l10n.sendViaInstead(fallbackNetwork),
              ),
            if (effectOf(event) case final effect?
                when effect != MessageEffect.invisibleInk)
              item(
                _MessageAction.replayEffect,
                Icons.replay_outlined,
                l10n.replayEffect,
              ),
            if (timeline != null && event.showsEditedMarkIn(timeline))
              item(_MessageAction.editHistory, Icons.history, l10n.editHistory),
            item(_MessageAction.info, Icons.info_outlined, l10n.info),
            if (controller.canReportSelectedEvent)
              item(
                _MessageAction.report,
                Icons.shield_outlined,
                l10n.reportMessage,
                destructive: true,
              ),
            if (controller.canBlockSelectedSender)
              item(
                _MessageAction.block,
                Icons.block_outlined,
                l10n.blockName(
                  event.senderFromMemoryOrFallback.calcDisplayname(),
                ),
                destructive: true,
              ),
            // Checks the message: outside selection mode it starts one, and in
            // it the message joins the selection. Left out for a message checked
            // already.
            if (!selected)
              item(
                _MessageAction.select,
                Icons.check_circle_outline,
                l10n.select,
              ),
          ],
  );

  if (!controller.mounted) return;
  controller.setMessageMenuOpen(false);
  try {
    switch (picked) {
      case _React(:final emoji):
        FeedbackCues.instance.reactionChosen(emoji);
        await room.sendReaction(event.eventId, emoji);
      case _PickReaction(:final position):
        if (!context.mounted) break;
        final emoji = await pickReactionEmoji(context, position);
        if (emoji == null || sentReactions.contains(emoji)) break;
        FeedbackCues.instance.reactionChosen(emoji);
        await room.sendReaction(event.eventId, emoji);
      case _MessageAction.reply:
        controller.replyAction(replyTo: event);
      case _MessageAction.thread:
        // The thread's view has none of the selected messages in it.
        controller.clearSelectedEvents();
        controller.enterThread(event.eventId);
      case _MessageAction.edit:
        controller.editSelectedEventAction();
      case _MessageAction.copy:
        controller.copyEventsAction();
      case _MessageAction.copyLink:
        if (link != null) {
          await Clipboard.setData(ClipboardData(text: link.text));
        }
      case _MessageAction.forward:
        await controller.forwardEventsAction();
      case _MessageAction.pin:
        controller.pinEvent();
      case _MessageAction.download:
        event.saveFileFromMenu(controller.context);
      case _MessageAction.delete:
        await controller.redactEventsAction();
      case _MessageAction.deleteForMe:
        await controller.redactEventsAction(forMe: true);
      case _MessageAction.info:
        controller.showEventInfo(event);
      case _MessageAction.report:
        await controller.reportEventAction();
      case _MessageAction.block:
        await controller.blockSenderAction();
      case _MessageAction.resendViaFallback:
        await controller.resendViaFallback(event);
      case _MessageAction.editHistory:
        controller.showEditHistory(event);
      case _MessageAction.replayEffect:
        replayMessageEffect(event);
      case _MessageAction.select:
        controller.onSelectMessage(event);
      case _MessageAction.cancelSending:
        await cancelSending(event);
      case _MessageAction.retry:
        if (timeline != null) FailedSend.retry(event, timeline);
      case _MessageAction.discardUnsent:
        if (timeline != null) await FailedSend.cancel(event, timeline);
    }
  } finally {
    // Also when an action was turned down halfway, as in its dialog.
    if (controller.mounted) controller.closeMenu();
  }
}

/// Lifts [bubble] out of the chat in [context] and opens the menu around
/// it, with [pill] above it and [items] in the card below, the first of
/// them focused when [focusFirst]. Completes with what was picked, or null
/// when the menu was dismissed or the bubble is not on screen.
Future<Object?> _showLiftedMenu(
  BuildContext context,
  LiftableBubbleState bubble, {
  required bool focusFirst,
  required Widget? pill,
  required List<PopupMenuEntry<Object>> items,
}) async {
  if (!context.mounted || !bubble.mounted) return null;
  // On the root navigator, so that the scrim covers the whole window and
  // the chat list beside the chat too.
  final navigator = Navigator.of(context, rootNavigator: true);
  final overlay = navigator.overlay?.context.findRenderObject();
  if (overlay is! RenderBox) return null;
  final from = bubble.rectIn(overlay);
  final picture = bubble.snapshot(MediaQuery.devicePixelRatioOf(context));
  if (from == null || picture == null) {
    picture?.dispose();
    return null;
  }
  bubble.lifted = true;
  return navigator.push(
    _MessageMenuRoute(
      bubble: bubble,
      picture: picture,
      from: from,
      overlay: overlay,
      pane: context,
      pill: pill,
      card: _ActionCard(items: items, focusFirst: focusFirst),
      reduceMotion: MediaQuery.disableAnimationsOf(context),
      barrierLabel: MaterialLocalizations.of(context).modalBarrierDismissLabel,
      themes: InheritedTheme.capture(from: context, to: navigator.context),
    ),
  );
}

/// The open menu: a route of its own, so that the rest of the app takes no
/// input meanwhile, and a tap on the scrim (the route's barrier), Escape and
/// Back close it.
class _MessageMenuRoute extends PopupRoute<Object> {
  final LiftableBubbleState bubble;

  /// The picture of [bubble] drawn over the scrim in its place.
  final ui.Image picture;

  /// Where [bubble] was when the menu opened, in [overlay]'s coordinates.
  /// The menu is laid out around it.
  final Rect from;

  /// The root navigator's overlay, which the menu covers.
  final RenderBox overlay;

  /// The chat page, whose pane the menu stays in.
  final BuildContext pane;

  final Widget? pill;
  final Widget card;

  /// Whether the platform asks for less motion: the menu then appears and
  /// goes at once, its bubble neither sliding nor shrinking.
  final bool reduceMotion;

  @override
  final String barrierLabel;

  final CapturedThemes themes;

  _MessageMenuRoute({
    required this.bubble,
    required this.picture,
    required this.from,
    required this.overlay,
    required this.pane,
    required this.pill,
    required this.card,
    required this.reduceMotion,
    required this.barrierLabel,
    required this.themes,
  });

  /// The bubble's way out and back, which the pill and the card grow and
  /// shrink on.
  late final CurvedAnimation move = CurvedAnimation(
    parent: animation!,
    curve: Curves.easeOutCubic,
    reverseCurve: Curves.easeInCubic,
  );

  @override
  Color? get barrierColor => null;

  @override
  bool get barrierDismissible => true;

  @override
  Duration get transitionDuration =>
      reduceMotion ? Duration.zero : const Duration(milliseconds: 320);

  @override
  Duration get reverseTransitionDuration =>
      reduceMotion ? Duration.zero : const Duration(milliseconds: 240);

  /// Where the chat pane is, in [overlay]'s coordinates, or null once the
  /// chat has closed.
  Rect? get paneRect {
    if (!pane.mounted) return null;
    final box = pane.findRenderObject();
    if (box is! RenderBox || !box.attached || !box.hasSize) return null;
    return MatrixUtils.transformRect(
      box.getTransformTo(overlay),
      Offset.zero & box.size,
    );
  }

  @override
  void install() {
    super.install();
    animation!.addStatusListener(_showBubbleWhenBack);
  }

  /// Once the picture is back in the bubble's place, the bubble shows
  /// itself again, in the frame the picture goes.
  void _showBubbleWhenBack(AnimationStatus status) {
    if (status == AnimationStatus.dismissed) bubble.lifted = false;
  }

  @override
  void dispose() {
    animation?.removeStatusListener(_showBubbleWhenBack);
    bubble.lifted = false;
    move.dispose();
    picture.dispose();
    super.dispose();
  }

  @override
  Widget buildPage(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
  ) => themes.wrap(_MessageMenuView(route: this, animation: animation));
}

enum _Part { bubble, pill, card }

class _MessageMenuView extends StatelessWidget {
  final _MessageMenuRoute route;
  final Animation<double> animation;

  const _MessageMenuView({required this.route, required this.animation});

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final windowInsets =
        MediaQuery.paddingOf(context) + MediaQuery.viewInsetsOf(context);
    final alignRight = route.bubble.alignRight;
    // The pill and the card grow out of the bubble's corner on its side.
    Widget grow(Widget child, Alignment alignment) => FadeTransition(
      opacity: animation,
      child: ScaleTransition(
        scale: Tween<double>(begin: 0.8, end: 1).animate(route.move),
        alignment: alignment,
        child: child,
      ),
    );
    final pill = route.pill;
    final pillPart = pill == null
        ? null
        : grow(pill, alignRight ? Alignment.bottomRight : Alignment.bottomLeft);
    final cardPart = grow(
      route.card,
      alignRight ? Alignment.topRight : Alignment.topLeft,
    );
    final bubblePart = _LiftedPicture(
      key: const ValueKey('message-menu-bubble'),
      picture: route.picture,
      lift: animation,
    );

    return Stack(
      key: const ValueKey('message-menu'),
      children: [
        // The scrim of the chat list's peek (showChatPeek), blur and all.
        // Taps go through it to the route's barrier, which closes the
        // menu.
        Positioned.fill(
          child: IgnorePointer(
            child: AnimatedBuilder(
              animation: animation,
              builder: (context, _) => BackdropFilter(
                filter: ui.ImageFilter.blur(
                  sigmaX: FluffyThemes.liftScrimBlur * animation.value,
                  sigmaY: FluffyThemes.liftScrimBlur * animation.value,
                ),
                child: ColoredBox(
                  color: colors.scrim.withValues(
                    alpha: FluffyThemes.liftScrimOpacity * animation.value,
                  ),
                ),
              ),
            ),
          ),
        ),
        Positioned.fill(
          child: Semantics(
            scopesRoute: true,
            namesRoute: true,
            explicitChildNodes: true,
            label: MaterialLocalizations.of(context).popupMenuLabel,
            child: AnimatedBuilder(
              animation: route.move,
              builder: (context, _) => LayoutBuilder(
                builder: (context, constraints) {
                  final window = constraints.biggest;
                  final pane = route.paneRect ?? Offset.zero & window;
                  return CustomMultiChildLayout(
                    delegate: _MenuLayout(
                      from: route.from,
                      home: route.bubble.rectIn(route.overlay) ?? route.from,
                      pane: pane,
                      insets: MessageMenuLayout.insetsOf(
                        pane,
                        window,
                        windowInsets,
                      ),
                      alignRight: alignRight,
                      progress: route.move.value,
                    ),
                    children: [
                      LayoutId(
                        id: _Part.bubble,
                        child: IgnorePointer(child: bubblePart),
                      ),
                      if (pillPart != null)
                        LayoutId(id: _Part.pill, child: pillPart),
                      LayoutId(id: _Part.card, child: cardPart),
                    ],
                  );
                },
              ),
            ),
          ),
        ),
      ],
    );
  }
}

/// Places the menu's parts by [MessageMenuLayout], laid out for the bubble
/// at [from], with the bubble [progress] of the way from [home], where it
/// is in the chat now, to its place in the menu. The pill and the card
/// move with it.
class _MenuLayout extends MultiChildLayoutDelegate {
  final Rect from;
  final Rect home;
  final Rect pane;
  final EdgeInsets insets;
  final bool alignRight;
  final double progress;

  _MenuLayout({
    required this.from,
    required this.home,
    required this.pane,
    required this.insets,
    required this.alignRight,
    required this.progress,
  });

  @override
  void performLayout(Size size) {
    final area = MessageMenuLayout.area(pane, insets);
    final pill = hasChild(_Part.pill)
        ? layoutChild(
            _Part.pill,
            BoxConstraints(maxWidth: area.width, maxHeight: area.height),
          )
        : null;
    final card = layoutChild(
      _Part.card,
      BoxConstraints(
        maxWidth: area.width,
        maxHeight: MessageMenuLayout.maxMenuHeight(
          bubbleHeight: from.height,
          pane: pane,
          insets: insets,
          pill: pill,
        ),
      ),
    );
    final layout = MessageMenuLayout.layOut(
      bubble: from,
      pane: pane,
      insets: insets,
      pill: pill,
      menu: card,
      alignRight: alignRight,
    );
    final bubble = Rect.lerp(home, layout.bubble, progress)!;
    layoutChild(_Part.bubble, BoxConstraints.tight(bubble.size));
    positionChild(_Part.bubble, bubble.topLeft);
    final dx = alignRight
        ? bubble.right - layout.bubble.right
        : bubble.left - layout.bubble.left;
    if (layout.pill case final pillRect?) {
      positionChild(
        _Part.pill,
        pillRect.topLeft + Offset(dx, bubble.top - layout.bubble.top),
      );
    }
    positionChild(
      _Part.card,
      layout.menu.topLeft + Offset(dx, bubble.bottom - layout.bubble.bottom),
    );
  }

  @override
  bool shouldRelayout(_MenuLayout oldDelegate) =>
      from != oldDelegate.from ||
      home != oldDelegate.home ||
      pane != oldDelegate.pane ||
      insets != oldDelegate.insets ||
      alignRight != oldDelegate.alignRight ||
      progress != oldDelegate.progress;
}

/// The picture of the lifted bubble, with the shadow it casts on the scrim
/// fading in as [lift] rises.
class _LiftedPicture extends StatelessWidget {
  final ui.Image picture;
  final Animation<double> lift;

  const _LiftedPicture({required this.picture, required this.lift, super.key});

  @override
  Widget build(BuildContext context) {
    // The shadow is the picture itself, blurred and darkened, so it takes
    // the bubble's shape: rounded corners, or a bare emoji's outline. As
    // CSS's `box-shadow: 0 14px 34px` in black at 65%: 14 down, blurred
    // with a sigma of half of 34.
    return Stack(
      clipBehavior: Clip.none,
      fit: StackFit.expand,
      children: [
        Positioned.fill(
          top: 14,
          bottom: -14,
          child: FadeTransition(
            opacity: lift,
            child: ImageFiltered(
              imageFilter: ui.ImageFilter.blur(sigmaX: 17, sigmaY: 17),
              child: ColorFiltered(
                colorFilter: ColorFilter.mode(
                  Colors.black.withValues(alpha: 0.65),
                  BlendMode.srcIn,
                ),
                child: RawImage(image: picture, fit: BoxFit.fill),
              ),
            ),
          ),
        ),
        RawImage(
          image: picture,
          fit: BoxFit.fill,
          filterQuality: FilterQuality.medium,
        ),
      ],
    );
  }
}

/// A shadow drawn as CSS draws `box-shadow: 0 [dy]px [blur]px` in black at
/// [alpha]: CSS blurs with a sigma of half the blur radius, while
/// [BoxShadow.blurRadius] stands for a sigma of 0.57735 times it plus 0.5.
BoxShadow _cssShadow({
  required double dy,
  required double blur,
  required double alpha,
}) => BoxShadow(
  color: Colors.black.withValues(alpha: alpha),
  offset: Offset(0, dy),
  blurRadius: (blur / 2 - 0.5) / 0.57735,
);

/// The soft shadow the pill and the card cast on the scrim, in place of the
/// tighter one of the app's menus, which reads as a dark outline there.
final _panelShadows = [_cssShadow(dy: 10, blur: 30, alpha: 0.5)];

/// A panel of the menu: [shape] filled with the app's menu colour over
/// [_panelShadows], its content clipped to it.
class _Panel extends StatelessWidget {
  final ShapeBorder shape;
  final Widget child;

  const _Panel({required this.shape, required this.child, super.key});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final menuTheme = PopupMenuTheme.of(context);
    return DecoratedBox(
      decoration: ShapeDecoration(shape: shape, shadows: _panelShadows),
      child: Material(
        type: MaterialType.card,
        shape: shape,
        color: menuTheme.color ?? theme.colorScheme.surfaceContainer,
        surfaceTintColor: menuTheme.surfaceTintColor,
        elevation: 0,
        clipBehavior: Clip.antiAlias,
        child: child,
      ),
    );
  }
}

/// The quick reactions above the lifted bubble, those already sent faded
/// and off, then a button for any other emoji when [pickAny], as the
/// reaction bar under a message selected in selection mode offers.
class _ReactionPill extends StatelessWidget {
  final Set<String> sent;

  /// The quick reactions, in order.
  final List<String> emoji;

  /// Whether the button for any other emoji shows: not where the room
  /// takes only the reactions it lists.
  final bool pickAny;

  const _ReactionPill({
    required this.sent,
    required this.emoji,
    required this.pickAny,
  });

  @override
  Widget build(BuildContext context) => _Panel(
    key: const ValueKey('message-menu-pill'),
    shape: const StadiumBorder(),
    // Narrower than the pill in a very narrow window, it shrinks to fit.
    child: FittedBox(
      fit: BoxFit.scaleDown,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 4),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (final emoji in this.emoji)
              IconButton(
                padding: EdgeInsets.zero,
                onPressed: sent.contains(emoji)
                    ? null
                    : () => Navigator.of(context).pop(_React(emoji)),
                icon: Opacity(
                  opacity: sent.contains(emoji) ? 0.33 : 1,
                  child: Text(emoji, style: const TextStyle(fontSize: 20)),
                ),
              ),
            if (pickAny)
              Builder(
                builder: (button) => IconButton(
                  padding: EdgeInsets.zero,
                  tooltip: L10n.of(context).addReaction,
                  icon: const Icon(Icons.add_reaction_outlined),
                  onPressed: () {
                    final box = button.findRenderObject()! as RenderBox;
                    Navigator.of(context).pop(
                      _PickReaction(
                        box.localToGlobal(box.size.center(Offset.zero)),
                      ),
                    );
                  },
                ),
              ),
          ],
        ),
      ),
    ),
  );
}

/// The actions under the lifted bubble, in a panel shaped as the app's
/// popup menus are. Its rows pop the menu's route with their values. When
/// [focusFirst], as when the keyboard opened the menu, the first row takes
/// focus, and the arrow keys move on from it.
class _ActionCard extends StatefulWidget {
  final List<PopupMenuEntry<Object>> items;
  final bool focusFirst;

  const _ActionCard({required this.items, required this.focusFirst});

  @override
  State<_ActionCard> createState() => _ActionCardState();
}

class _ActionCardState extends State<_ActionCard> {
  /// Holds the rows' focus nodes, itself never focused.
  final _rows = FocusNode(skipTraversal: true, canRequestFocus: false);

  /// Popup menus' widths: whole steps from two to five of 56 dp.
  static const double _widthStep = 56;

  @override
  void initState() {
    super.initState();
    if (widget.focusFirst) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _rows.traversalDescendants.firstOrNull?.requestFocus();
      });
    }
  }

  @override
  void dispose() {
    _rows.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => _Panel(
    key: const ValueKey('message-menu-card'),
    shape:
        PopupMenuTheme.of(context).shape ??
        RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppConfig.borderRadius),
        ),
    child: ConstrainedBox(
      constraints: const BoxConstraints(
        minWidth: 2 * _widthStep,
        maxWidth: 5 * _widthStep,
      ),
      child: IntrinsicWidth(
        stepWidth: _widthStep,
        child: Semantics(
          role: SemanticsRole.menu,
          explicitChildNodes: true,
          child: Focus(
            focusNode: _rows,
            child: SingleChildScrollView(
              padding: const EdgeInsets.symmetric(
                vertical: MenuRows.menuPadding,
              ),
              child: ListBody(children: widget.items),
            ),
          ),
        ),
      ),
    ),
  );
}
