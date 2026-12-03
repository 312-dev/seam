// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:fluffychat/config/app_config.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pages/chat/chat.dart';
import 'package:fluffychat/pages/chat/reaction_emoji_popover.dart';
import 'package:fluffychat/utils/edited_mark.dart';
import 'package:fluffychat/utils/feedback_cues.dart';
import 'package:fluffychat/utils/matrix_sdk_extensions/event_extension.dart';
import 'package:fluffychat/utils/merged_contacts/send_router.dart';
import 'package:fluffychat/utils/message_effects.dart';
import 'package:fluffychat/widgets/menu_row.dart';
import 'package:material_ui/material_ui.dart';
import 'package:matrix/matrix.dart';

enum _MessageAction {
  reply,
  thread,
  edit,
  copy,
  forward,
  pin,
  download,
  delete,
  info,
  report,
  block,
  resendViaFallback,
  replayEffect,
  editHistory,
}

/// A quick reaction picked from the row at the top of the menu.
class _React {
  final String emoji;
  const _React(this.emoji);
}

/// The button at the end of the reaction row, which picks any emoji.
class _PickReaction {
  const _PickReaction();
}

/// Shows the actions for [event] at [position], as opened by a right click.
///
/// Each action is the one the selection app bar runs, pointed at this
/// message alone ([ChatController.openMenuFor]): nothing is selected, and a
/// selection made before stays as it is. Replying and editing end it, as
/// they need the composer that selection mode hides.
Future<void> showMessageContextMenu(
  ChatController controller,
  Event event,
  Offset position,
) async {
  if (event.redacted) return;
  final context = controller.context;
  final l10n = L10n.of(context);
  // Reacting to and replying to this message happen in its own room, which
  // in a merged contact's chat need not be the room the composer sends to.
  final room = controller.roomForEvent(event, SendAction.reaction);
  controller.openMenuFor(event);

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

  // showMenu below opens in the root navigator's overlay, which in the
  // two-pane layout is wider than the chat pane's own overlay and starts at
  // the window's left edge.
  final overlay =
      Overlay.of(context, rootOverlay: true).context.findRenderObject()
          as RenderBox;
  final local = overlay.globalToLocal(position);
  final canSend = room.canSendDefaultMessages;
  final fallbackNetwork = controller.fallbackNetworkName(event);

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

  controller.setMessageMenuOpen(true);
  final picked = await showMenu<Object>(
    context: context,
    useRootNavigator: true,
    position: RelativeRect.fromRect(
      local & Size.zero,
      Offset.zero & overlay.size,
    ),
    items: [
      if (canSend)
        PopupMenuItem<Object>(
          enabled: false,
          padding: const EdgeInsets.symmetric(horizontal: 4),
          child: Builder(
            builder: (context) => Row(
              mainAxisSize: .min,
              children: [
                for (final emoji in AppConfig.defaultReactions)
                  IconButton(
                    padding: EdgeInsets.zero,
                    onPressed: sentReactions.contains(emoji)
                        ? null
                        : () => Navigator.of(context).pop(_React(emoji)),
                    icon: Opacity(
                      opacity: sentReactions.contains(emoji) ? 0.33 : 1,
                      child: Text(emoji, style: const TextStyle(fontSize: 20)),
                    ),
                  ),
                // Any other emoji, as the reaction bar under a message
                // selected by a long press offers.
                IconButton(
                  padding: EdgeInsets.zero,
                  tooltip: l10n.customReaction,
                  icon: const Icon(Icons.add_reaction_outlined),
                  onPressed: () =>
                      Navigator.of(context).pop(const _PickReaction()),
                ),
              ],
            ),
          ),
        ),
      if (canSend) const PopupMenuDivider(),
      if (canSend) item(_MessageAction.reply, Icons.reply_outlined, l10n.reply),
      if (canSend && controller.activeThreadId == null)
        item(_MessageAction.thread, Icons.message_outlined, l10n.replyInThread),
      if (controller.canEditSelectedEvents)
        item(_MessageAction.edit, Icons.edit_outlined, l10n.edit),
      item(_MessageAction.copy, Icons.copy_outlined, l10n.copyToClipboard),
      item(_MessageAction.forward, Icons.forward_outlined, l10n.forward),
      if (controller.canPinSelectedEvents)
        item(_MessageAction.pin, Icons.push_pin_outlined, l10n.pinMessage),
      if (controller.canSaveSelectedEvent)
        item(
          _MessageAction.download,
          Icons.download_outlined,
          l10n.downloadFile,
        ),
      if (controller.canRedactSelectedEvents)
        item(_MessageAction.delete, Icons.delete_outlined, l10n.redactMessage),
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
      item(_MessageAction.info, Icons.info_outlined, l10n.messageInfo),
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
          l10n.blockUser,
          destructive: true,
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
      case _PickReaction():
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
      case _MessageAction.forward:
        await controller.forwardEventsAction();
      case _MessageAction.pin:
        controller.pinEvent();
      case _MessageAction.download:
        event.saveFileFromMenu(controller.context);
      case _MessageAction.delete:
        await controller.redactEventsAction();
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
    }
  } finally {
    // Also when an action was turned down halfway, as in its dialog.
    if (controller.mounted) controller.closeMenu();
  }
}
