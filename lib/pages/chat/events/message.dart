// SPDX-FileCopyrightText: 2019-Present Christian Kußowski
// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';
import 'dart:math';

import 'package:clock/clock.dart';
import 'package:collection/collection.dart';
import 'package:emoji_picker_flutter/emoji_picker_flutter.dart';
import 'package:fluffychat/config/setting_keys.dart';
import 'package:fluffychat/config/themes.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pages/chat/effects/message_effect_bubble.dart';
import 'package:fluffychat/pages/chat/effects/message_effect_replay_link.dart';
import 'package:fluffychat/utils/adaptive_bottom_sheet.dart';
import 'package:fluffychat/utils/bridge_send_status.dart';
import 'package:fluffychat/utils/date_time_extension.dart';
import 'package:fluffychat/utils/edit_history.dart';
import 'package:fluffychat/utils/edited_mark.dart';
import 'package:fluffychat/utils/feedback_cues.dart';
import 'package:fluffychat/utils/haptics.dart';
import 'package:fluffychat/utils/matrix_features.dart';
import 'package:fluffychat/utils/matrix_sdk_extensions/matrix_locals.dart';
import 'package:fluffychat/utils/merged_contacts/network_colors.dart';
import 'package:fluffychat/utils/merged_contacts/routed_event.dart';
import 'package:fluffychat/utils/merged_contacts/send_router.dart';
import 'package:fluffychat/utils/message_effects.dart';
import 'package:fluffychat/utils/ordered_send.dart';
import 'package:fluffychat/utils/pending_media.dart';
import 'package:fluffychat/utils/room_features.dart';
import 'package:fluffychat/utils/room_kind.dart';
import 'package:fluffychat/widgets/avatar.dart';
import 'package:fluffychat/widgets/matrix.dart';
import 'package:fluffychat/widgets/member_actions_popup_menu_button.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:matrix/matrix.dart';

import '../../../config/app_config.dart';
import '../read_status_mark.dart';
import '../sticker_picker_dialog.dart';
import 'liftable_bubble.dart';
import 'media_caption.dart';
import 'message_content.dart';
import 'message_detections.dart';
import 'message_reactions.dart';
import 'reply_content.dart';
import 'sender_online_status.dart';
import 'sender_user_builder.dart';
import 'state_message.dart';
import 'swipe_to_reply.dart';

/// The keys that open the focused message's menu, as they open a context
/// menu on Windows and Linux.
const _menuKeys = [
  SingleActivator(LogicalKeyboardKey.f10, shift: true),
  SingleActivator(LogicalKeyboardKey.contextMenu),
];

class Message extends StatelessWidget {
  /// The size of a sender's avatar beside their run in a group; the
  /// run's bubbles start 8dp past it.
  static const double senderAvatarSize = 32;

  /// The room a message's row keeps at its sides, within the timeline's own
  /// inset (see ChatKeyline).
  static const double rowInset = 8;

  /// The radius of a bubble's corners, but where it joins a neighbour from
  /// the same sender.
  static const double bubbleRadius = 20;

  /// The distance from a bubble's outer edge to where the line under it
  /// (time, read mark, badges, edited mark, Replay link) starts or ends: the
  /// user's line ends this far in from the bubble's right edge, someone
  /// else's starts this far in from its left edge.
  static const double statusLineInset = 8;

  final Event event;
  final Event? nextEvent;
  final Event? previousEvent;
  final bool displayReadMarker;

  /// The key of the "New messages" divider, by which the chat finds it
  /// to land on it when it opens.
  final Key? readMarkerKey;
  final void Function(Event) onSelect;

  /// Opens the message's menu, for a right click or a long press on its
  /// bubble, which the menu lifts out of the timeline, or [byKeyboard] for
  /// Shift+F10 or the Menu key on the focused row.
  final void Function(Event, LiftableBubbleState, {bool byKeyboard})?
  onContextMenu;
  final void Function(Event) onInfoTab;
  final void Function(String) scrollToEventId;
  final void Function() onSwipe;
  final void Function() onMention;
  final void Function() onEdit;
  final void Function(String eventId)? enterThread;
  final bool longPressSelect;
  final bool selected;
  final bool singleSelected;

  /// Hides the reaction picker shown under a single selected message.
  final bool hideReactionPicker;
  final Timeline timeline;

  /// Whether the chat just jumped to this message, which brightens its
  /// bubble for a moment (see [BubbleHighlight]).
  final bool highlightMarker;
  final bool animateIn;
  final bool wallpaperMode;

  /// Shown beside the time in a merged contact's chat when this message is
  /// on a different network than the one before it.
  final Widget? networkBadge;

  /// The colour of the network this message was sent on, from
  /// [NetworkColors.bubbleColorOf], or null for the theme's. The user's own
  /// bubble is this one flat colour, so in a merged contact's chat the
  /// thread shows at a glance which network each of their messages used.
  final Color? networkColor;
  final Set<String> bigEmojis;

  /// Shows the message's time under its bubble, as a tap on the bubble
  /// asks for.
  final bool timeRevealed;

  /// Called when the bubble is tapped outside selection mode, to show or
  /// hide its time.
  final void Function(Event)? onToggleTime;

  /// Called when the user taps a message that failed to send or that its
  /// bridge did not deliver, or its mark or status line, to ask for the
  /// options (retry, send another way, cancel, or send again).
  final void Function(Event)? onFailedOptions;

  /// The network a failed message was sent through, named in its status
  /// line, or null in a chat with one network.
  final String? failedNetworkName;

  /// Set when the room's bridge reported this own message as not delivered
  /// to the other network (see [BridgeSendFailures]). The message then shows
  /// as failed, as one that never reached the server does.
  final BridgeSendFailure? bridgeFailure;

  /// Marks the user's newest message as sent once the server has it, and
  /// as read once its readers' receipts reach it, see [ReadStatusMark].
  final bool showDeliveryStatus;

  /// Whether the earlier versions of this message are unfolded above it (see
  /// [EditHistoryStack]). Its status line then reads "Current", with a link
  /// that hides them again.
  final bool editHistoryOpen;

  /// Called with this message when its "Edited" mark is tapped, to unfold
  /// its earlier versions, and with null to fold them away.
  final void Function(Event?)? onEditHistory;

  /// Set when this draws an earlier version of an edited message (see
  /// [EditHistory]): the label under it, such as "Original · 6:02 PM", in
  /// place of its status line. The version is faded and takes no input, and
  /// the sender's name and avatar stay with the current message.
  final String? versionLabel;

  /// Whether the message above this one (the older [nextEvent]) shows a line
  /// under its bubble. In a run from one sender the two bubbles then stand
  /// apart: the gap between them is the full one and their facing corners
  /// round, as between senders. See [showsStatusLine].
  final bool upperShowsStatusLine;

  const Message(
    this.event, {
    this.nextEvent,
    this.previousEvent,
    this.displayReadMarker = false,
    this.readMarkerKey,
    this.longPressSelect = false,
    required this.bigEmojis,
    required this.onSelect,
    this.onContextMenu,
    required this.onInfoTab,
    required this.scrollToEventId,
    required this.onSwipe,
    this.selected = false,
    required this.onEdit,
    required this.singleSelected,
    this.hideReactionPicker = false,
    required this.timeline,
    this.highlightMarker = false,
    this.animateIn = false,
    this.wallpaperMode = false,
    required this.onMention,
    this.networkBadge,
    this.networkColor,
    required this.enterThread,
    this.timeRevealed = false,
    this.onToggleTime,
    this.onFailedOptions,
    this.failedNetworkName,
    this.bridgeFailure,
    this.showDeliveryStatus = false,
    this.editHistoryOpen = false,
    this.onEditHistory,
    this.versionLabel,
    this.upperShowsStatusLine = false,
    super.key,
  });

  /// Whether [event] has a line under its bubble: its time, network, edit
  /// mark, delivery state or earlier-version label, or the Replay link of an
  /// effect message. [timeRevealed], [selected], [showDeliveryStatus],
  /// [hasNetworkBadge], [editHistoryOpen] and [versionLabel] are the
  /// message's own, as [Message] takes them, and [bridgeFailed] says
  /// whether it has a [bridgeFailure]. The timeline asks this of a
  /// message's older neighbour to set [upperShowsStatusLine].
  static bool showsStatusLine({
    required Event event,
    required Timeline timeline,
    required bool ownMessage,
    required bool reduceMotion,
    bool selected = false,
    bool timeRevealed = false,
    bool showDeliveryStatus = false,
    bool hasNetworkBadge = false,
    bool editHistoryOpen = false,
    bool bridgeFailed = false,
    String? versionLabel,
  }) {
    if (versionLabel != null) return true;
    final sending = event.status == EventStatus.sending;
    // A photo or video says it is sending with the ring over its media.
    final mediaShowsSending =
        sending &&
        const {
          MessageTypes.Image,
          MessageTypes.Video,
        }.contains(event.messageType);
    return (!editHistoryOpen &&
            event.status.isSent &&
            (selected || timeRevealed)) ||
        (ownMessage && showDeliveryStatus && event.status.isSent) ||
        hasNetworkBadge ||
        event.showsEditedMarkIn(timeline) ||
        event.status == EventStatus.error ||
        (ownMessage && bridgeFailed) ||
        (sending && !mediaShowsSending) ||
        MessageEffectReplayLink.showsLink(event, reduceMotion: reduceMotion);
  }

  @override
  Widget build(BuildContext context) {
    final type = event.type;
    if (!{
      EventTypes.Message,
      EventTypes.Sticker,
      PollEventContent.startType,
    }.contains(type)) {
      return _buildMessage(context, 1, 1);
    }
    final ownMessage = event.senderId == Matrix.of(context).client.userID;
    final ownLine = showsStatusLine(
      event: event,
      timeline: timeline,
      ownMessage: ownMessage,
      reduceMotion: MediaQuery.disableAnimationsOf(context),
      selected: selected,
      timeRevealed: timeRevealed,
      showDeliveryStatus: showDeliveryStatus,
      hasNetworkBadge: networkBadge != null,
      editHistoryOpen: editHistoryOpen,
      bridgeFailed: bridgeFailure != null,
      versionLabel: versionLabel,
    );
    // The gap, the corners and the line open and close together.
    return _LineOpen(
      open: ownLine,
      builder: (context, own) => _LineOpen(
        open: upperShowsStatusLine,
        builder: (context, upper) => _buildMessage(context, own, upper),
      ),
    );
  }

  /// The message with the line under its bubble [ownOpen] open (0 to 1) and
  /// the line under the message above [upperOpen] open.
  Widget _buildMessage(BuildContext context, double ownOpen, double upperOpen) {
    final theme = Theme.of(context);

    if (!{
      EventTypes.Message,
      EventTypes.Sticker,
      PollEventContent.startType,
    }.contains(event.type)) {
      if (event.type.startsWith('m.call.')) {
        return const SizedBox.shrink();
      }
      return StateMessage(event);
    }

    if (event.type == EventTypes.Message &&
        event.messageType == EventTypes.KeyVerificationRequest) {
      return StateMessage(event);
    }

    final versionLabel = this.versionLabel;
    final client = Matrix.of(context).client;
    final ownMessage = event.senderId == client.userID;
    final alignment = ownMessage ? Alignment.topRight : Alignment.topLeft;

    var color = theme.colorScheme.surfaceContainerHigh;
    // Unfolded, an edited message has its earlier versions above it, each a
    // bubble of its own rather than a joined run.
    final standsApart = editHistoryOpen || versionLabel != null;
    final nextEventSameSender =
        !standsApart &&
        nextEvent != null &&
        {EventTypes.Message, EventTypes.Sticker}.contains(nextEvent!.type) &&
        nextEvent!.senderId == event.senderId &&
        nextEvent!.originServerTs.sameEnvironment(event.originServerTs);

    final previousEventSameSender =
        !standsApart &&
        previousEvent != null &&
        {
          EventTypes.Message,
          EventTypes.Sticker,
        }.contains(previousEvent!.type) &&
        previousEvent!.senderId == event.senderId &&
        previousEvent!.originServerTs.sameEnvironment(event.originServerTs);

    final networkColor = ownMessage ? this.networkColor : null;
    final onNetworkColor = networkColor == null
        ? null
        : NetworkColors.foregroundOn(networkColor);
    final (ownBubbleColor, onOwnBubbleColor) = theme.ownBubbleColors(
      networkColor,
    );
    final textColor = ownMessage
        ? onOwnBubbleColor
        : theme.colorScheme.onSurface;

    final linkColor =
        onNetworkColor ??
        (ownMessage
            ? theme.brightness == Brightness.light
                  ? theme.colorScheme.primaryFixed
                  : theme.colorScheme.onTertiaryContainer
            : theme.colorScheme.primary);

    final rowMainAxisAlignment = ownMessage
        ? MainAxisAlignment.end
        : MainAxisAlignment.start;

    final displayEvent = event.getDisplayEvent(timeline);
    // Bubbles in a run from one sender join on the sender's side: the two
    // corners facing a neighbor in the run are tight, the rest fully round.
    const hardCorner = Radius.circular(4);
    const roundedCorner = Radius.circular(bubbleRadius);
    // A line under a bubble keeps the next bubble apart: the corners facing
    // each other across it round, by how far the line is open.
    final joinAbove = nextEventSameSender
        ? Radius.lerp(hardCorner, roundedCorner, upperOpen)!
        : roundedCorner;
    final joinBelow = previousEventSameSender
        ? Radius.lerp(hardCorner, roundedCorner, ownOpen)!
        : roundedCorner;
    final borderRadius = BorderRadius.only(
      topLeft: ownMessage ? roundedCorner : joinAbove,
      topRight: ownMessage ? joinAbove : roundedCorner,
      bottomLeft: ownMessage ? roundedCorner : joinBelow,
      bottomRight: ownMessage ? joinBelow : roundedCorner,
    );
    const avatarSize = Avatar.defaultSize;
    // A group names each sender once, small and grey above the first bubble
    // of their run, and shows their avatar beside the last one; the bubbles
    // of the run line up 8dp past the avatar. A direct chat has no names or
    // avatars and its bubbles start at the edge.
    final showSender = !ownMessage && !event.room.isOneToOne;
    // The sender's name goes over the first version and their avatar beside
    // the current message.
    final firstOfRun = !nextEventSameSender && !editHistoryOpen;
    final lastOfRun = !previousEventSameSender && versionLabel == null;
    final bubbleIndent = showSender ? senderAvatarSize + 8 : 0.0;
    // A bridge's placeholder for an attachment shows as a media tile, and
    // then as the media its edit brings, so it sits outside a bubble too.
    final fromPendingMedia = PendingMedia.of(event) != null;
    // Once its attachment has not come for the [PendingMedia.timeout], the
    // placeholder is the message's text with a label, which sits in a
    // bubble like any text.
    final timedOut =
        PendingMedia.of(displayEvent)?.isTimedOut(clock.now()) ?? false;
    // A reply shows the message it answers in the bubble, above its own.
    final quotesReply =
        event.inReplyToEventId(includingFallback: false) != null;
    // A photo, video or sticker is a bubble of its own, with no colour,
    // border or padding around it: a caption is a text bubble under it
    // (see [MediaCaption]). A message that is one big emoji
    // ([MessageContent.isBigEmoji]) has no bubble either, nor padding at
    // its sides (see [MessageContent.noBubble]), unless it quotes a reply,
    // whose colours are made to sit on the bubble. Judged by the message as
    // shown, since an edit can bring the media of a placeholder or change
    // the text.
    final captionBelow = hasMediaCaption(displayEvent);
    final bareEmoji =
        MessageContent.isBigEmoji(displayEvent, bigEmojis) && !quotesReply;
    final noBubble =
        (fromPendingMedia && !timedOut) ||
        ({
              MessageTypes.Video,
              MessageTypes.Image,
              MessageTypes.Sticker,
            }.contains(displayEvent.messageType) &&
            !displayEvent.redacted) ||
        bareEmoji;

    if (ownMessage) color = ownBubbleColor;

    final sentReactions = <String>{};
    if (singleSelected) {
      sentReactions.addAll(
        event
            .aggregatedEvents(timeline, RelationshipTypes.reaction)
            .where(
              (event) =>
                  event.senderId == event.room.client.userID &&
                  event.type == 'm.reaction',
            )
            .map(
              (event) => event.content
                  .tryGetMap<String, Object?>('m.relates_to')
                  ?.tryGet<String>('key'),
            )
            .whereType<String>(),
      );
    }

    final hasReactions = MessageReactions.any(event, timeline);

    final threadChildren = event.aggregatedEvents(
      timeline,
      RelationshipTypes.thread,
    );
    // An edit flagged com.beeper.dont_render_edited (a bridge filling in a
    // placeholder) does not count; see showsEditedMark.
    final isEdited = versionLabel == null && event.showsEditedMarkIn(timeline);

    // What the bridge of the message's room takes, if it has one: a swipe
    // replies, a double tap and the reaction row react, only where it does.
    final features = RoomFeatures.of(event.room);

    final showReactionPicker =
        singleSelected &&
        !hideReactionPicker &&
        event.room.canSendDefaultMessages &&
        features.allowsReactions;
    final quickReactions = features.quickReactions(AppConfig.defaultReactions);

    final enterThread = this.enterThread;
    final sender = event.senderFromMemoryOrFallback;
    // A moderator or admin badge before the sender's name, except where
    // roles mean little, such as a bridged chat whose bridge makes its bot
    // and puppets admins (see MatrixFeature.roleBadges).
    final showRoleBadge =
        sender.powerLevel.role != PowerLevelRole.user &&
        MatrixFeatures.forClient(
          event.room.client,
        ).isRelevant(MatrixFeature.roleBadges, room: event.room);

    final wallpaperTextShadow = !wallpaperMode
        ? null
        : [
            Shadow(
              offset: Offset(0.0, 0.0),
              blurRadius: 2,
              color: theme.colorScheme.surface,
            ),
          ];
    final eventStateTextColor = theme.colorScheme.onSurfaceVariant;
    final showTime =
        versionLabel == null &&
        !editHistoryOpen &&
        event.status.isSent &&
        (selected || timeRevealed);
    final bridgeFailure = this.bridgeFailure;
    // Sending, failed, or (on the newest) sent and then read where the
    // network says so: one mark that animates between them, see
    // [ReadStatusMark].
    final showSentMark =
        versionLabel == null &&
        ownMessage &&
        showDeliveryStatus &&
        event.status.isSent &&
        bridgeFailure == null;
    // A photo or video says it is sending with the ring over its media
    // (MediaSendingIndicator), and nothing else does, so the sending mark
    // is not a second loader beside it.
    final mediaShowsSending =
        event.status == EventStatus.sending &&
        const {
          MessageTypes.Image,
          MessageTypes.Video,
        }.contains(event.messageType);
    final showStatusMark =
        versionLabel == null &&
        ownMessage &&
        (showSentMark ||
            (event.status == EventStatus.sending && !mediaShowsSending));
    // A failed message keeps its bubble colour. An outlined error circle
    // beside the bubble and a line under it say it was not sent, or that
    // its bridge did not deliver it, and both open its options.
    final failed =
        ownMessage &&
        (event.status == EventStatus.error || bridgeFailure != null);
    final openFailedOptions = onFailedOptions == null
        ? null
        : () => onFailedOptions!(event);
    // The line under the bubble: its time, network, edit mark and delivery
    // state, each only when there is something to say.
    final hasStatusLine = showsStatusLine(
      event: event,
      timeline: timeline,
      ownMessage: ownMessage,
      reduceMotion: MediaQuery.disableAnimationsOf(context),
      selected: selected,
      timeRevealed: timeRevealed,
      showDeliveryStatus: showDeliveryStatus,
      hasNetworkBadge: networkBadge != null,
      editHistoryOpen: editHistoryOpen,
      bridgeFailed: bridgeFailure != null,
      versionLabel: versionLabel,
    );

    // The status line's parts, apart, so that under an effect message the
    // Replay link can carry them on its own line (MessageEffectReplayLink).
    final shownTime = !showTime
        ? null
        : selected
        ? event.originServerTs.localizedDetailedTime(context)
        : event.originServerTs.localizedTimeOfDay(context);
    final timeStyle = TextStyle(
      color: eventStateTextColor,
      fontSize: 12,
      shadows: wallpaperTextShadow,
    );
    final failedNetworkName = this.failedNetworkName;
    // The line starts at its inset from the bubble's edge, so no item opens
    // with a space; the gap between items is one a space wide.
    const itemGap = SizedBox(width: 4);
    final statusItems = <Widget>[];
    void addItem(Widget item, {bool gap = false}) {
      if (gap && (shownTime != null || statusItems.isNotEmpty)) {
        statusItems.add(itemGap);
      }
      statusItems.add(item);
    }

    if (failed) {
      addItem(
        GestureDetector(
          key: const ValueKey('failed-send-status'),
          behavior: HitTestBehavior.opaque,
          onTap: openFailedOptions,
          child: Text(
            bridgeFailure != null
                ? L10n.of(context).notDeliveredTapForOptions
                : failedNetworkName == null
                ? L10n.of(context).notSentTapForOptions
                : L10n.of(context).notSentViaNetwork(failedNetworkName),
            style: TextStyle(
              fontSize: 12,
              color: theme.colorScheme.error,
              shadows: wallpaperTextShadow,
            ),
          ),
        ),
      );
    }
    if (!failed && networkBadge != null) addItem(networkBadge!);
    if (versionLabel != null) {
      addItem(Text(versionLabel, style: timeStyle));
    } else if (isEdited && !failed && editHistoryOpen) {
      addItem(
        Text(
          '${L10n.of(context).editHistoryCurrent} · '
          '${cachedEditHistory(event, timeline).currentTime.localizedTimeOfDay(context)} · ',
          style: timeStyle,
        ),
      );
      addItem(
        GestureDetector(
          key: const ValueKey('hide-edits'),
          behavior: HitTestBehavior.opaque,
          onTap: () => onEditHistory?.call(null),
          child: Text(
            L10n.of(context).hideEdits,
            style: timeStyle.copyWith(color: theme.colorScheme.primary),
          ),
        ),
      );
    } else if (isEdited && !failed) {
      // Tapping the mark unfolds the earlier versions of the message.
      addItem(
        GestureDetector(
          key: const ValueKey('edited-mark'),
          behavior: HitTestBehavior.opaque,
          onTap: onEditHistory == null || longPressSelect
              ? null
              : () => onEditHistory!(event),
          child: Text(
            L10n.of(context).edited,
            style: TextStyle(
              color: onEditHistory == null
                  ? eventStateTextColor
                  : theme.colorScheme.primary,
              fontSize: 12,
              shadows: wallpaperTextShadow,
            ),
          ),
        ),
        gap: true,
      );
    }
    // A photo or video says it is sending with its ring over the media
    // alone (MediaSendingIndicator); other messages spell it out beside
    // the mark.
    if (event.status == EventStatus.sending && !mediaShowsSending) {
      addItem(
        Text(
          switch (event.fileSendingStatus) {
            _ when isQueuedToSend(event) => L10n.of(context).queued,
            null => L10n.of(context).sending,
            FileSendingStatus.generatingThumbnail => L10n.of(
              context,
            ).generatingThumbnail,
            FileSendingStatus.encrypting => L10n.of(context).encrypting,
            FileSendingStatus.uploading => L10n.of(context).uploading,
          },
          style: TextStyle(
            color: eventStateTextColor,
            fontSize: 12,
            shadows: wallpaperTextShadow,
          ),
        ),
      );
    }
    if (showStatusMark) {
      addItem(
        ReadStatusMark(
          event: event,
          timeline: timeline,
          color: eventStateTextColor,
        ),
        gap: true,
      );
    }
    // The line sits 4dp under the bubble and [statusLineInset] in from its
    // outer edge.
    // The bubbles sit on the left or the right of the screen whatever the
    // text direction, so the line does too; the avatar's room is on the
    // bubble's start side.
    final rtl = Directionality.of(context) == TextDirection.rtl;
    // The line beside a bubble's reaction chips is as wide as its content
    // and padded only on the bubble's edge it starts from (see
    // StatusLineBesideChips); the Replay link carries a full-width one.
    Widget lineRow(List<Widget> items, {required bool compact}) => Padding(
      padding: compact
          ? EdgeInsets.only(
              top: 4,
              left: ownMessage ? 0 : statusLineInset + (rtl ? 0 : bubbleIndent),
              right: ownMessage ? statusLineInset : 0,
            )
          : EdgeInsets.only(
              top: 4,
              left: statusLineInset + (rtl ? 0 : bubbleIndent),
              right: statusLineInset + (rtl ? bubbleIndent : 0),
            ),
      child: Row(
        textDirection: TextDirection.ltr,
        mainAxisSize: compact ? MainAxisSize.min : MainAxisSize.max,
        mainAxisAlignment: ownMessage ? .end : .start,
        children: items,
      ),
    );
    final lineItems = [
      // The time of a message shows on demand, when it is selected or
      // its bubble was tapped; the timeline's separators carry the time
      // otherwise.
      // The time gives way first where the line is short of room, as on a
      // narrow window or with large text.
      if (shownTime != null)
        Flexible(
          child: Text(
            shownTime,
            style: timeStyle,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
        ),
      ...statusItems,
    ];
    final statusLine = lineRow(lineItems, compact: false);
    // A message coming in shows its status line once its bubble has: the
    // line alone, with its sending mark, would stand where the media is
    // about to open. Under an effect message the Replay link carries the
    // line instead.
    Widget withLine(
      Widget bubbleRow,
      ValueNotifier<bool> bubbleEntered,
      BubbleExtents bubbleExtents,
    ) => effectOf(event) != null
        ? bubbleRow
        : BubbleAndStatusLine(
            extents: bubbleExtents,
            atEnd: ownMessage,
            edgeInset: !ownMessage && !rtl ? bubbleIndent : 0,
            onBelowChanged: () => const BelowBubbleChanged().dispatch(context),
            bubble: bubbleRow,
            line: ValueListenableBuilder(
              valueListenable: bubbleEntered,
              builder: (context, entered, _) => _SizeReveal(
                child: entered && hasStatusLine
                    ? lineRow(lineItems, compact: true)
                    : null,
              ),
            ),
          );

    // Bubbles of one sender sit a pixel apart on each side, and a line under
    // a bubble takes the full 8dp row padding back on both sides of it, so
    // the line has 16dp to the next bubble, as between senders. The newest
    // message keeps its pixel above the composer.
    final rowPaddingTop = nextEventSameSender ? 1 + 7 * upperOpen : 8.0;
    final rowPaddingBottom = versionLabel != null
        ? 8.0
        : previousEvent == null
        ? 1.0
        : previousEventSameSender
        ? 1 + 7 * ownOpen
        : 8.0;
    // The row's tap target reaches into the row's padding so it does not
    // end flush against the avatar and bubbles. Next to a message from the
    // same sender, with no line between them, there is only a pixel of
    // padding to reach into.
    const highlightInsetX = 6.0;
    final highlightInsetTop = min(rowPaddingTop, 4.0);
    final highlightInsetBottom = min(rowPaddingBottom, 4.0);
    // Under an effect message whose Replay line is the last thing in it,
    // the line takes the space below the message into its own box, so taps
    // there are the link's.
    final replayOwnsBottom =
        effectOf(event) != null &&
        !showReactionPicker &&
        threadChildren.isEmpty &&
        !displayReadMarker;

    // Whether the bubble animates in (see [_AnimateIn]); the status line
    // comes in after it.
    final bubbleAnimatesIn =
        animateIn && !MessageEffectBubble.ownsEntrance(event);

    // The next message of the run, when nothing but this bubble's reaction
    // chips would sit between the two bubbles: the chips hang over the gap
    // to it unless its bubble reaches under them (BubbleWithReactions.below).
    final chipsHangOver =
        previousEventSameSender &&
            rowPaddingBottom == 1 &&
            effectOf(event) == null &&
            !showReactionPicker &&
            threadChildren.isEmpty &&
            !displayReadMarker
        ? previousEvent?.eventId
        : null;

    // Whether the row has keyboard focus, which rings the bubble.
    return _RowFocus(
      animatesIn: bubbleAnimatesIn,
      eventId: event.eventId,
      builder: (rowFocused, bubbleEntered, bubbleExtents, liftable) => Center(
        child: Column(
          mainAxisSize: .min,
          crossAxisAlignment: .stretch,
          children: [
            SwipeToReply(
              key: ValueKey(event.transactionId ?? event.eventId),
              rightToLeft: AppSettings.swipeRightToLeftToReply.value,
              onReply: features.allowsReply ? onSwipe : null,
              // A reply goes out on the network of the message it answers.
              color: this.networkColor,
              child: Container(
                padding: EdgeInsets.only(
                  left: rowInset,
                  right: rowInset,
                  top: rowPaddingTop,
                  // The "New messages" line under the row takes the row's
                  // bottom padding below itself.
                  bottom: replayOwnsBottom || displayReadMarker
                      ? 0
                      : rowPaddingBottom,
                ),
                child: Column(
                  mainAxisSize: .min,
                  crossAxisAlignment: ownMessage ? .end : .start,
                  children: <Widget>[
                    Stack(
                      clipBehavior: Clip.none,
                      children: [
                        Positioned(
                          top: -highlightInsetTop,
                          bottom: replayOwnsBottom
                              ? rowPaddingBottom - highlightInsetBottom
                              : -highlightInsetBottom,
                          left: -highlightInsetX,
                          right: -highlightInsetX,
                          // The row takes taps and keyboard focus, but paints
                          // nothing under the pointer, for focus or when
                          // selected: a pointer over the row leaves it as it is,
                          // focus shows as a ring around the bubble, and a
                          // selected message as its filled check.
                          // Shift+F10 and the Menu key open the focused
                          // message's menu, as a right click does.
                          child: CallbackShortcuts(
                            bindings: onContextMenu == null
                                ? const {}
                                : {
                                    for (final key in _menuKeys)
                                      key: () {
                                        final bubble = liftable.currentState;
                                        if (bubble == null) return;
                                        onContextMenu!(
                                          event,
                                          bubble,
                                          byKeyboard: true,
                                        );
                                      },
                                  },
                            child: InkWell(
                              hoverColor: Colors.transparent,
                              focusColor: Colors.transparent,
                              onFocusChange: (focused) =>
                                  rowFocused.value = focused,
                              enableFeedback: !selected,
                              onTap: longPressSelect
                                  ? null
                                  : () => onSelect(event),
                              borderRadius: BorderRadius.circular(
                                AppConfig.borderRadius / 2,
                              ),
                            ),
                          ),
                        ),
                        Row(
                          crossAxisAlignment: .start,
                          mainAxisAlignment: rowMainAxisAlignment,
                          children: [
                            if (longPressSelect && !event.redacted)
                              SizedBox(
                                height: avatarSize,
                                width: avatarSize,
                                child: IconButton(
                                  padding: EdgeInsets.zero,
                                  tooltip: L10n.of(context).select,
                                  icon: Icon(
                                    selected
                                        ? Icons.check_circle
                                        : Icons.circle_outlined,
                                  ),
                                  onPressed: () => onSelect(event),
                                ),
                              ),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: .start,
                                mainAxisSize: .min,
                                children: [
                                  if (showSender && firstOfRun)
                                    Padding(
                                      padding: EdgeInsets.only(
                                        left: bubbleIndent,
                                        bottom: 4,
                                      ),
                                      child: Row(
                                        children: [
                                          if (showRoleBadge)
                                            Padding(
                                              padding: const EdgeInsets.only(
                                                right: 2.0,
                                              ),
                                              child: Icon(
                                                sender.powerLevel.role ==
                                                        PowerLevelRole.moderator
                                                    ? Icons
                                                          .add_moderator_outlined
                                                    : Icons
                                                          .admin_panel_settings,
                                                size: 12,
                                                color: eventStateTextColor,
                                              ),
                                            ),
                                          Flexible(
                                            child: SenderUserBuilder(
                                              event: event,
                                              builder: (context, fetchedUser) =>
                                                  Text(
                                                    fetchedUser
                                                            ?.calcDisplayname() ??
                                                        sender
                                                            .calcDisplayname(),
                                                    style: TextStyle(
                                                      color:
                                                          eventStateTextColor,
                                                      fontSize: 12,
                                                      shadows:
                                                          wallpaperTextShadow,
                                                    ),
                                                    maxLines: 1,
                                                    overflow:
                                                        TextOverflow.ellipsis,
                                                  ),
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                  withLine(
                                    Opacity(
                                      opacity: versionLabel == null ? 1 : 0.4,
                                      child: Row(
                                        crossAxisAlignment: .end,
                                        children: [
                                          if (showSender)
                                            // Stands on the bubble's bottom edge, not
                                            // on the chips hanging under it. Outside
                                            // the sizing boxes so that taps on the
                                            // lifted avatar still reach it.
                                            RaisedByOverhang(
                                              extents: bubbleExtents,
                                              child: Padding(
                                                padding: const EdgeInsets.only(
                                                  right: 8,
                                                ),
                                                child: SizedBox(
                                                  width: senderAvatarSize,
                                                  child: lastOfRun
                                                      ? SenderUserBuilder(
                                                          event: event,
                                                          builder: (context, fetchedUser) {
                                                            final user =
                                                                fetchedUser ??
                                                                sender;
                                                            return SenderOnlineStatus(
                                                              userId: event
                                                                  .senderId,
                                                              child: Avatar(
                                                                mxContent: user
                                                                    .avatarUrl,
                                                                name: user
                                                                    .calcDisplayname(),
                                                                onTap: () =>
                                                                    showMemberActionsPopupMenu(
                                                                      context:
                                                                          context,
                                                                      user:
                                                                          user,
                                                                      onMention:
                                                                          onMention,
                                                                    ),
                                                                size:
                                                                    senderAvatarSize,
                                                              ),
                                                            );
                                                          },
                                                        )
                                                      : null,
                                                ),
                                              ),
                                            ),
                                          Expanded(
                                            child: Container(
                                              alignment: alignment,
                                              // Reactions sit on the bubble's bottom corner
                                              // away from the sender's side, as a chip that
                                              // overlaps the bubble edge.
                                              // The data detector chips hang under the
                                              // sender's side (see MessageDetections).
                                              child: _FailedMarkerFrame(
                                                show: failed,
                                                onTap: openFailedOptions,
                                                child: MessageDetections(
                                                  event: event,
                                                  enabled: !longPressSelect,
                                                  builder: (context, wrapBubble, chips) => BubbleWithReactions(
                                                    extents: bubbleExtents,
                                                    eventId: event.eventId,
                                                    below: chipsHangOver,
                                                    entered: bubbleEntered,
                                                    assist: chips,
                                                    reactionsAtEnd: !ownMessage,
                                                    reactions: hasReactions
                                                        ? MessageReactions(
                                                            event,
                                                            timeline,
                                                          )
                                                        : null,
                                                    bubble: wrapBubble(
                                                      LiftableBubble(
                                                        key: liftable,
                                                        alignRight: ownMessage,
                                                        builder: (_, lift) => GestureDetector(
                                                          onDoubleTap:
                                                              AppSettings
                                                                      .doubleTapToReact
                                                                      .value &&
                                                                  event
                                                                      .room
                                                                      .canSendDefaultMessages &&
                                                                  features.allowsReaction(
                                                                    AppSettings
                                                                        .doubleTapReaction
                                                                        .value,
                                                                  )
                                                              ? () {
                                                                  final emoji =
                                                                      AppSettings
                                                                          .doubleTapReaction
                                                                          .value;
                                                                  FeedbackCues
                                                                      .instance
                                                                      .reactionChosen(
                                                                        emoji,
                                                                      );
                                                                  final existingReaction = event
                                                                      .aggregatedEvents(
                                                                        timeline,
                                                                        RelationshipTypes
                                                                            .reaction,
                                                                      )
                                                                      .firstWhereOrNull(
                                                                        (e) =>
                                                                            e.senderId ==
                                                                                event.room.client.userID &&
                                                                            e.content
                                                                                    .tryGetMap<
                                                                                      String,
                                                                                      Object?
                                                                                    >(
                                                                                      'm.relates_to',
                                                                                    )
                                                                                    ?.tryGet<String>('key') ==
                                                                                emoji,
                                                                      );
                                                                  if (existingReaction !=
                                                                      null) {
                                                                    existingReaction
                                                                        .redactEvent();
                                                                  } else {
                                                                    event
                                                                        .roomFor(
                                                                          SendAction
                                                                              .reaction,
                                                                        )
                                                                        .sendReaction(
                                                                          event
                                                                              .eventId,
                                                                          emoji,
                                                                        );
                                                                  }
                                                                }
                                                              : null,
                                                          onTap: longPressSelect
                                                              ? null
                                                              : failed &&
                                                                    openFailedOptions !=
                                                                        null
                                                              ? openFailedOptions
                                                              : onToggleTime ==
                                                                    null
                                                              ? null
                                                              : () =>
                                                                    onToggleTime!(
                                                                      event,
                                                                    ),
                                                          // A long press opens the
                                                          // menu as a right click
                                                          // does; in selection mode
                                                          // the checks take taps
                                                          // and a long press does
                                                          // nothing.
                                                          onLongPress:
                                                              longPressSelect ||
                                                                  onContextMenu ==
                                                                      null
                                                              ? null
                                                              : () {
                                                                  Haptics
                                                                      .instance
                                                                      .messageMenuOpened();
                                                                  onContextMenu!(
                                                                    event,
                                                                    lift,
                                                                  );
                                                                },
                                                          onSecondaryTapUp:
                                                              onContextMenu ==
                                                                  null
                                                              ? null
                                                              : (_) =>
                                                                    onContextMenu!(
                                                                      event,
                                                                      lift,
                                                                    ),
                                                          // A message sent with an effect
                                                          // performs it from here.
                                                          child: MessageEffectBubble(
                                                            key: ValueKey(
                                                              'effect-${event.transactionId ?? event.eventId}',
                                                            ),
                                                            event: event,
                                                            ownMessage:
                                                                ownMessage,
                                                            bubbleColor:
                                                                noBubble
                                                                ? Colors
                                                                      .transparent
                                                                : networkColor ??
                                                                      color,
                                                            onBubbleColor:
                                                                textColor,
                                                            borderRadius:
                                                                borderRadius,
                                                            child: _AnimateIn(
                                                              key: ValueKey(
                                                                event.transactionId ??
                                                                    event
                                                                        .eventId,
                                                              ),
                                                              animateIn:
                                                                  bubbleAnimatesIn,
                                                              entered:
                                                                  bubbleEntered,
                                                              child: ValueListenableBuilder(
                                                                valueListenable:
                                                                    rowFocused,
                                                                builder:
                                                                    (
                                                                      context,
                                                                      focused,
                                                                      child,
                                                                    ) => DecoratedBox(
                                                                      key: const ValueKey(
                                                                        'message_focus_ring',
                                                                      ),
                                                                      position:
                                                                          DecorationPosition
                                                                              .foreground,
                                                                      decoration: BoxDecoration(
                                                                        border:
                                                                            focused
                                                                            ? Border.all(
                                                                                color: theme.colorScheme.primary,
                                                                                width: 2,
                                                                              )
                                                                            : null,
                                                                        borderRadius:
                                                                            borderRadius,
                                                                      ),
                                                                      child:
                                                                          child,
                                                                    ),
                                                                child: Container(
                                                                  decoration: BoxDecoration(
                                                                    color:
                                                                        noBubble
                                                                        ? Colors
                                                                              .transparent
                                                                        : color,
                                                                    borderRadius:
                                                                        borderRadius,
                                                                  ),
                                                                  clipBehavior:
                                                                      Clip.antiAlias,
                                                                  child: BubbleHighlight(
                                                                    active:
                                                                        highlightMarker,
                                                                    overContent:
                                                                        noBubble,
                                                                    child: Container(
                                                                      decoration: BoxDecoration(
                                                                        borderRadius: BorderRadius.circular(
                                                                          AppConfig
                                                                              .borderRadius,
                                                                        ),
                                                                      ),
                                                                      constraints: const BoxConstraints(
                                                                        maxWidth:
                                                                            325,
                                                                      ),
                                                                      child: Column(
                                                                        mainAxisSize:
                                                                            .min,
                                                                        // The caption
                                                                        // bubble sits on
                                                                        // the media's
                                                                        // side.
                                                                        crossAxisAlignment:
                                                                            captionBelow &&
                                                                                ownMessage
                                                                            ? CrossAxisAlignment.end
                                                                            : CrossAxisAlignment.start,
                                                                        children: <Widget>[
                                                                          if (quotesReply)
                                                                            ReplyEventBuilder(
                                                                              event: event,
                                                                              timeline: timeline,
                                                                              builder:
                                                                                  (
                                                                                    context,
                                                                                    foundReplyEvent,
                                                                                  ) {
                                                                                    final replyEvent =
                                                                                        foundReplyEvent ??
                                                                                        Event(
                                                                                          eventId:
                                                                                              event.inReplyToEventId() ??
                                                                                              '\$fake_event_id',
                                                                                          content: {
                                                                                            'msgtype': 'm.text',
                                                                                            'body': '...',
                                                                                          },
                                                                                          senderId: event.senderId,
                                                                                          type: 'm.room.message',
                                                                                          room: event.room,
                                                                                          status: EventStatus.sent,
                                                                                          originServerTs: DateTime.now(),
                                                                                        );
                                                                                    return Padding(
                                                                                      padding: const EdgeInsets.only(
                                                                                        left: 16,
                                                                                        right: 16,
                                                                                        top: 8,
                                                                                      ),
                                                                                      child: Material(
                                                                                        color: Colors.transparent,
                                                                                        borderRadius: ReplyContent.borderRadius,
                                                                                        child: InkWell(
                                                                                          borderRadius: ReplyContent.borderRadius,
                                                                                          onTap: () => scrollToEventId(
                                                                                            replyEvent.eventId,
                                                                                          ),
                                                                                          child: AbsorbPointer(
                                                                                            child: ReplyContent(
                                                                                              replyEvent,
                                                                                              ownMessage: ownMessage,
                                                                                              foregroundColor: onNetworkColor,
                                                                                              timeline: timeline,
                                                                                            ),
                                                                                          ),
                                                                                        ),
                                                                                      ),
                                                                                    );
                                                                                  },
                                                                            ),
                                                                          MessageContent(
                                                                            displayEvent,
                                                                            fromPendingMedia:
                                                                                fromPendingMedia,
                                                                            noBubble:
                                                                                bareEmoji,
                                                                            // With no bubble behind it, an
                                                                            // emote's "*" before the emoji
                                                                            // is drawn as text on the chat.
                                                                            textColor:
                                                                                bareEmoji
                                                                                ? theme.colorScheme.onSurface
                                                                                : textColor,
                                                                            linkColor:
                                                                                linkColor,
                                                                            onInfoTab:
                                                                                onInfoTab,
                                                                            borderRadius:
                                                                                borderRadius,
                                                                            timeline:
                                                                                timeline,
                                                                            selected:
                                                                                selected,
                                                                            bigEmojis:
                                                                                bigEmojis,
                                                                            captionBelow:
                                                                                captionBelow,
                                                                          ),
                                                                          if (captionBelow)
                                                                            Padding(
                                                                              padding: const EdgeInsets.only(
                                                                                top: 4,
                                                                              ),
                                                                              child: MediaCaption(
                                                                                displayEvent,
                                                                                color: color,
                                                                                textColor: textColor,
                                                                                linkColor: linkColor,
                                                                                borderRadius: borderRadius,
                                                                              ),
                                                                            ),
                                                                        ],
                                                                      ),
                                                                    ),
                                                                  ),
                                                                ),
                                                              ),
                                                            ),
                                                          ),
                                                        ),
                                                      ),
                                                    ),
                                                  ),
                                                ),
                                              ),
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                    bubbleEntered,
                                    bubbleExtents,
                                  ),
                                  // Under an effect message the Replay link
                                  // carries the status line, right under the
                                  // bubble.
                                  if (effectOf(event) != null)
                                    MessageEffectReplayLink(
                                      event: event,
                                      ownMessage: ownMessage,
                                      indent: bubbleIndent,
                                      time: shownTime,
                                      status: statusItems,
                                      statusLine: hasStatusLine
                                          ? statusLine
                                          : null,
                                      timeStyle: timeStyle,
                                      shadows: wallpaperTextShadow,
                                      bottomPadding: replayOwnsBottom
                                          ? rowPaddingBottom
                                          : 0,
                                    ),
                                  Padding(
                                    padding: EdgeInsets.only(
                                      left: bubbleIndent,
                                    ),
                                    child: Align(
                                      alignment: ownMessage
                                          ? Alignment.bottomRight
                                          : Alignment.bottomLeft,
                                      child: AnimatedSize(
                                        duration:
                                            FluffyThemes.animationDuration,
                                        curve: FluffyThemes.animationCurve,
                                        child: showReactionPicker
                                            ? Padding(
                                                padding: const EdgeInsets.all(
                                                  4.0,
                                                ),
                                                child: Material(
                                                  elevation: 4,
                                                  borderRadius:
                                                      BorderRadius.circular(
                                                        AppConfig.borderRadius,
                                                      ),
                                                  shadowColor: theme
                                                      .colorScheme
                                                      .surface
                                                      .withAlpha(128),
                                                  child: SingleChildScrollView(
                                                    scrollDirection:
                                                        Axis.horizontal,
                                                    child: Row(
                                                      mainAxisSize: .min,
                                                      children: [
                                                        ...quickReactions.map(
                                                          (emoji) => IconButton(
                                                            padding:
                                                                EdgeInsets.zero,
                                                            icon: Center(
                                                              child: Opacity(
                                                                opacity:
                                                                    sentReactions
                                                                        .contains(
                                                                          emoji,
                                                                        )
                                                                    ? 0.33
                                                                    : 1,
                                                                child: Text(
                                                                  emoji,
                                                                  style:
                                                                      const TextStyle(
                                                                        fontSize:
                                                                            20,
                                                                      ),
                                                                  textAlign:
                                                                      TextAlign
                                                                          .center,
                                                                ),
                                                              ),
                                                            ),
                                                            onPressed:
                                                                sentReactions
                                                                    .contains(
                                                                      emoji,
                                                                    )
                                                                ? null
                                                                : () {
                                                                    Haptics
                                                                        .instance
                                                                        .reactionChosen();
                                                                    onSelect(
                                                                      event,
                                                                    );
                                                                    event
                                                                        .roomFor(
                                                                          SendAction
                                                                              .reaction,
                                                                        )
                                                                        .sendReaction(
                                                                          event
                                                                              .eventId,
                                                                          emoji,
                                                                        );
                                                                  },
                                                          ),
                                                        ),
                                                        if (features
                                                            .allowsAnyReaction)
                                                          IconButton(
                                                            icon: const Icon(
                                                              Icons
                                                                  .add_reaction_outlined,
                                                            ),
                                                            tooltip: L10n.of(
                                                              context,
                                                            ).addReaction,
                                                            onPressed: () async {
                                                              final emoji = await showAdaptiveBottomSheet<String>(
                                                                context:
                                                                    context,
                                                                builder: (context) => Scaffold(
                                                                  appBar: AppBar(
                                                                    title: Text(
                                                                      L10n.of(
                                                                        context,
                                                                      ).customReaction,
                                                                    ),
                                                                    leading: CloseButton(
                                                                      onPressed: () =>
                                                                          Navigator.of(
                                                                            context,
                                                                          ).pop(
                                                                            null,
                                                                          ),
                                                                    ),
                                                                  ),
                                                                  body: SizedBox(
                                                                    height: double
                                                                        .infinity,
                                                                    // The Stickers tab picks an image
                                                                    // pack's custom emoji, only where
                                                                    // the bridge takes those as
                                                                    // reactions.
                                                                    child: DefaultTabController(
                                                                      length:
                                                                          features
                                                                              .allowsCustomEmojiReactions
                                                                          ? 2
                                                                          : 1,
                                                                      child: Column(
                                                                        children: [
                                                                          if (features
                                                                              .allowsCustomEmojiReactions)
                                                                            TabBar(
                                                                              tabs: [
                                                                                Tab(
                                                                                  text: L10n.of(
                                                                                    context,
                                                                                  ).emojis,
                                                                                ),
                                                                                Tab(
                                                                                  text: L10n.of(
                                                                                    context,
                                                                                  ).stickers,
                                                                                ),
                                                                              ],
                                                                            ),
                                                                          Expanded(
                                                                            child: TabBarView(
                                                                              children: [
                                                                                EmojiPicker(
                                                                                  onEmojiSelected:
                                                                                      (
                                                                                        _,
                                                                                        emoji,
                                                                                      ) =>
                                                                                          Navigator.of(
                                                                                            context,
                                                                                          ).pop(
                                                                                            emoji.emoji,
                                                                                          ),
                                                                                  config: Config(
                                                                                    locale: Localizations.localeOf(
                                                                                      context,
                                                                                    ),
                                                                                    emojiViewConfig: const EmojiViewConfig(
                                                                                      backgroundColor: Colors.transparent,
                                                                                    ),
                                                                                    bottomActionBarConfig: const BottomActionBarConfig(
                                                                                      enabled: false,
                                                                                    ),
                                                                                    categoryViewConfig: CategoryViewConfig(
                                                                                      initCategory: Category.SMILEYS,
                                                                                      backspaceColor: theme.colorScheme.primary,
                                                                                      iconColor: theme.colorScheme.primary.withAlpha(
                                                                                        128,
                                                                                      ),
                                                                                      iconColorSelected: theme.colorScheme.primary,
                                                                                      indicatorColor: theme.colorScheme.primary,
                                                                                      backgroundColor: theme.colorScheme.surface,
                                                                                    ),
                                                                                    skinToneConfig: SkinToneConfig(
                                                                                      dialogBackgroundColor: Color.lerp(
                                                                                        theme.colorScheme.surface,
                                                                                        theme.colorScheme.primaryContainer,
                                                                                        0.75,
                                                                                      )!,
                                                                                      indicatorColor: theme.colorScheme.onSurface,
                                                                                    ),
                                                                                  ),
                                                                                ),
                                                                                if (features.allowsCustomEmojiReactions)
                                                                                  StickerPickerDialog(
                                                                                    room: event.room,
                                                                                    usage: ImagePackUsage.emoticon,
                                                                                    onSelected:
                                                                                        (
                                                                                          sticker,
                                                                                        ) =>
                                                                                            Navigator.of(
                                                                                              context,
                                                                                            ).pop(
                                                                                              sticker.url.toString(),
                                                                                            ),
                                                                                  ),
                                                                              ],
                                                                            ),
                                                                          ),
                                                                        ],
                                                                      ),
                                                                    ),
                                                                  ),
                                                                ),
                                                              );
                                                              if (emoji ==
                                                                  null) {
                                                                return;
                                                              }
                                                              if (sentReactions
                                                                  .contains(
                                                                    emoji,
                                                                  )) {
                                                                return;
                                                              }
                                                              FeedbackCues
                                                                  .instance
                                                                  .reactionChosen(
                                                                    emoji,
                                                                  );
                                                              onSelect(event);

                                                              await event
                                                                  .roomFor(
                                                                    SendAction
                                                                        .reaction,
                                                                  )
                                                                  .sendReaction(
                                                                    event
                                                                        .eventId,
                                                                    emoji,
                                                                  );
                                                            },
                                                          ),
                                                      ],
                                                    ),
                                                  ),
                                                ),
                                              )
                                            : const SizedBox.shrink(),
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                    if (enterThread != null)
                      AnimatedSize(
                        duration: FluffyThemes.animationDuration,
                        curve: FluffyThemes.animationCurve,
                        alignment: Alignment.bottomCenter,
                        child: threadChildren.isEmpty
                            ? const SizedBox.shrink()
                            : Padding(
                                padding: const EdgeInsets.only(
                                  top: 2.0,
                                  bottom: 8.0,
                                  left: avatarSize + 8,
                                ),
                                child: ConstrainedBox(
                                  constraints: const BoxConstraints(
                                    maxWidth: FluffyThemes.columnWidth * 1.5,
                                  ),
                                  child: TextButton.icon(
                                    style: TextButton.styleFrom(
                                      shape: RoundedRectangleBorder(
                                        borderRadius: BorderRadius.circular(4),
                                      ),
                                      foregroundColor: theme
                                          .colorScheme
                                          .onSecondaryContainer,
                                      backgroundColor:
                                          theme.colorScheme.secondaryContainer,
                                    ),
                                    onPressed: () => enterThread(event.eventId),
                                    icon: const Icon(Icons.message),
                                    label: Text(
                                      '${L10n.of(context).countReplies(threadChildren.length)} | ${L10n.of(context).senderMessage(threadChildren.first.senderId == event.room.client.userID ? L10n.of(context).you : threadChildren.first.senderFromMemoryOrFallback.calcDisplayname(), threadChildren.first.calcLocalizedBody(MatrixLocals(L10n.of(context))))}',
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                    ),
                                  ),
                                ),
                              ),
                      ),
                  ],
                ),
              ),
            ),
            // The "New messages" line spans the chat under the bubble, so
            // it stays where it is while the bubble is swiped to reply.
            if (displayReadMarker)
              Padding(
                padding: EdgeInsets.only(
                  left: rowInset,
                  right: rowInset,
                  bottom: rowPaddingBottom,
                ),
                child: Row(
                  key: readMarkerKey,
                  children: [
                    Expanded(
                      child: Divider(
                        color: theme.colorScheme.surfaceContainerHighest,
                      ),
                    ),
                    Container(
                      margin: const EdgeInsets.symmetric(
                        horizontal: 4,
                        vertical: 16.0,
                      ),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 2,
                      ),
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(
                          AppConfig.borderRadius / 3,
                        ),
                        color: theme.colorScheme.surface.withAlpha(128),
                      ),
                      child: Text(
                        L10n.of(context).newMessagesDivider,
                        style: TextStyle(fontSize: 11),
                      ),
                    ),
                    Expanded(
                      child: Divider(
                        color: theme.colorScheme.surfaceContainerHighest,
                      ),
                    ),
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// Opens the space for [child] under the bubble from the top while it fades
/// in, and closes it again while the last child shown fades out, when
/// [child] turns null. The line with a message's time comes and goes this
/// way when the message is selected or its time revealed, so the timeline
/// moves smoothly instead of jumping. A child present when this is first
/// built shows at once, as when a message scrolls into view.
/// Builds with how far a line under a bubble is open, from 0 to 1, moving
/// to the new value over [FluffyThemes.animationDuration] when [open]
/// changes (at once under reduced motion). It starts at its value, so a
/// message scrolled into view does not animate.
class _LineOpen extends StatelessWidget {
  final bool open;
  final Widget Function(BuildContext context, double amount) builder;

  const _LineOpen({required this.open, required this.builder});

  @override
  Widget build(BuildContext context) => TweenAnimationBuilder<double>(
    tween: Tween(end: open ? 1 : 0),
    duration: MediaQuery.disableAnimationsOf(context)
        ? Duration.zero
        : FluffyThemes.animationDuration,
    curve: FluffyThemes.animationCurve,
    builder: (context, amount, _) => builder(context, amount),
  );
}

class _SizeReveal extends StatefulWidget {
  final Widget? child;

  const _SizeReveal({required this.child});

  @override
  State<_SizeReveal> createState() => _SizeRevealState();
}

class _SizeRevealState extends State<_SizeReveal>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;
  late final CurvedAnimation _animation;

  /// The child on screen, kept while the space closes.
  late Widget? _child = widget.child;

  /// Read from the last build; didUpdateWidget runs before the next one.
  bool _reduceMotion = false;

  @override
  void initState() {
    super.initState();
    // Made here rather than on first use, which may come in
    // didUpdateWidget with the next child already in place.
    _controller = AnimationController(
      vsync: this,
      duration: FluffyThemes.animationDuration,
      value: widget.child == null ? 0 : 1,
    )..addStatusListener(_onStatus);
    _animation = CurvedAnimation(
      parent: _controller,
      curve: FluffyThemes.animationCurve,
    );
  }

  void _onStatus(AnimationStatus status) {
    if (status.isDismissed && widget.child == null && mounted) {
      setState(() => _child = null);
    }
  }

  @override
  void didUpdateWidget(covariant _SizeReveal oldWidget) {
    super.didUpdateWidget(oldWidget);
    final child = widget.child;
    if (child != null) {
      _child = child;
      if (_reduceMotion) {
        _controller.value = 1;
      } else {
        _controller.forward();
      }
    } else if (oldWidget.child != null) {
      if (_reduceMotion) {
        _controller.value = 0;
        _child = null;
      } else {
        _controller.reverse();
      }
    }
  }

  @override
  void dispose() {
    _animation.dispose();
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    _reduceMotion = MediaQuery.disableAnimationsOf(context);
    final child = _child;
    if (child == null) return const SizedBox.shrink();
    // As SizeTransition, but as wide as the child, which the line needs to
    // sit beside reaction chips (see BubbleAndStatusLine).
    return AnimatedBuilder(
      animation: _animation,
      builder: (context, child) => ClipRect(
        child: Align(
          alignment: Alignment.topLeft,
          widthFactor: 1,
          heightFactor: max(0.0, _animation.value),
          child: child,
        ),
      ),
      child: FadeTransition(opacity: _animation, child: child),
    );
  }
}

class _AnimateIn extends StatefulWidget {
  final bool animateIn;

  /// Set once the bubble is fully in: when the entrance has run, or at
  /// once for a message that does not animate in.
  final ValueNotifier<bool> entered;
  final Widget child;
  const _AnimateIn({
    required this.animateIn,
    required this.entered,
    required this.child,
    super.key,
  });

  @override
  State<_AnimateIn> createState() => __AnimateInState();
}

class __AnimateInState extends State<_AnimateIn> {
  bool _animationFinished = false;

  /// Whether this message has animated in. It keeps its [AnimatedSize]
  /// once [_AnimateIn.animateIn] turns off again, as it does when the next
  /// event arrives; dropping it would rebuild the message's whole subtree
  /// and lose its state, such as a pending attachment's swap to the media
  /// a bridge's edit brings.
  bool _animated = false;

  Timer? _enteredBackstop;

  /// Reports the bubble in, outside of a build.
  void _enter() {
    _enteredBackstop?.cancel();
    if (mounted && !widget.entered.value) widget.entered.value = true;
  }

  @override
  void dispose() {
    _enteredBackstop?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (widget.animateIn) _animated = true;
    if (!_animated) {
      if (!widget.entered.value) {
        WidgetsBinding.instance.addPostFrameCallback((_) => _enter());
      }
      return widget.child;
    }
    if (!_animationFinished) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        setState(() {
          _animationFinished = true;
        });
        // The size animation reports its end (onEnd), but not when the
        // bubble's size does not change; this is for that case.
        _enteredBackstop ??= Timer(FluffyThemes.animationDuration * 2, _enter);
      });
    }

    return AnimatedSize(
      duration: FluffyThemes.animationDuration,
      curve: FluffyThemes.animationCurve,
      onEnd: _enter,
      child: _animationFinished ? widget.child : const SizedBox.shrink(),
    );
  }
}

/// Brightens a message's bubble for a moment when the chat jumps to it, as
/// from a search result, a notification or a reply: the bubble lightens in
/// 150 ms, holds for 1.5 s and fades back to its own colour over 1 s. The
/// light lies over the bubble's fill and under its text, so the text keeps
/// its colour. A message without a bubble, such as a picture or a sticker,
/// gets a fainter light over its content instead.
class BubbleHighlight extends StatefulWidget {
  /// Whether the chat just jumped to this message. The flash runs once
  /// each time this turns on.
  final bool active;

  /// Whether the light goes over [child] rather than under it, for a
  /// message without a bubble.
  final bool overContent;

  final Widget child;

  const BubbleHighlight({
    required this.active,
    required this.overContent,
    required this.child,
    super.key,
  });

  /// How long the whole flash takes, after which the chat forgets the jump.
  static const duration = Duration(milliseconds: 150 + 1500 + 1000);

  @override
  State<BubbleHighlight> createState() => BubbleHighlightState();
}

class BubbleHighlightState extends State<BubbleHighlight>
    with SingleTickerProviderStateMixin {
  late final AnimationController _flash = AnimationController(
    vsync: this,
    duration: BubbleHighlight.duration,
  );

  late final Animation<double> _amount = TweenSequence([
    TweenSequenceItem(
      tween: Tween(
        begin: 0.0,
        end: 1.0,
      ).chain(CurveTween(curve: Curves.easeOut)),
      weight: 150,
    ),
    TweenSequenceItem(tween: ConstantTween(1.0), weight: 1500),
    TweenSequenceItem(
      tween: Tween(
        begin: 1.0,
        end: 0.0,
      ).chain(CurveTween(curve: Curves.easeOut)),
      weight: 1000,
    ),
  ]).animate(_flash);

  /// How bright the bubble is now: 0 in its own colour, 1 at the brightest.
  double get amount => _flash.isAnimating ? _amount.value : 0;

  @override
  void initState() {
    super.initState();
    if (widget.active) _flash.forward(from: 0);
  }

  @override
  void didUpdateWidget(BubbleHighlight oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.active && !oldWidget.active) _flash.forward(from: 0);
  }

  @override
  void dispose() {
    _flash.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: _flash,
    builder: (context, child) {
      final value = amount;
      // Towards white: about 15% lighter on a bubble, a little less over a
      // picture.
      final light = Colors.white.withValues(
        alpha: (widget.overContent ? 0.12 : 0.16) * value,
      );
      return DecoratedBox(
        position: widget.overContent
            ? DecorationPosition.foreground
            : DecorationPosition.background,
        decoration: BoxDecoration(
          color: value == 0 ? Colors.transparent : light,
        ),
        child: child,
      );
    },
    child: widget.child,
  );
}

/// Keeps whether a message's row has keyboard focus, for [builder] to ring
/// the bubble with while it does, and whether its bubble has come in, for
/// the parts of the row that wait for it. A row that [animatesIn] starts
/// with its bubble not in. The row, the message [eventId]'s, leaves out of
/// its height what its reaction chips hang over the next bubble with
/// ([ReleasedOverhang]).
class _RowFocus extends StatefulWidget {
  final bool animatesIn;
  final String eventId;
  final Widget Function(
    ValueNotifier<bool> focused,
    ValueNotifier<bool> bubbleEntered,
    BubbleExtents bubbleExtents,
    GlobalKey<LiftableBubbleState> liftable,
  )
  builder;

  const _RowFocus({
    required this.animatesIn,
    required this.eventId,
    required this.builder,
  });

  @override
  State<_RowFocus> createState() => _RowFocusState();
}

class _RowFocusState extends State<_RowFocus> {
  final _focused = ValueNotifier(false);
  late final _bubbleEntered = ValueNotifier(!widget.animatesIn);

  /// What the reaction chips and assist chips leave around the bubble.
  final _bubbleExtents = BubbleExtents();

  /// The bubble, which the row's menu keys lift by.
  final _liftable = GlobalKey<LiftableBubbleState>();

  @override
  void dispose() {
    _focused.dispose();
    _bubbleEntered.dispose();
    _bubbleExtents.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ReleasedOverhang(
    extents: _bubbleExtents,
    eventId: widget.eventId,
    child: widget.builder(_focused, _bubbleEntered, _bubbleExtents, _liftable),
  );
}

/// [child] with the outlined error circle of a message that failed to send
/// on its left, vertically centred on it, as iMessage marks one. The circle
/// opens the message's options. Without [show] it is [child] alone.
class _FailedMarkerFrame extends StatelessWidget {
  final bool show;
  final VoidCallback? onTap;
  final Widget child;

  const _FailedMarkerFrame({
    required this.show,
    required this.onTap,
    required this.child,
  });

  @override
  Widget build(BuildContext context) {
    if (!show) return child;
    final error = Theme.of(context).colorScheme.error;
    return Row(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        Semantics(
          button: true,
          label: L10n.of(context).messageNotSent,
          child: GestureDetector(
            key: const ValueKey('failed-send-marker'),
            behavior: HitTestBehavior.opaque,
            onTap: onTap,
            child: Padding(
              padding: const EdgeInsets.only(right: 8),
              child: Container(
                width: 20,
                height: 20,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  border: Border.all(color: error, width: 1.5),
                ),
                child: Text(
                  '!',
                  style: TextStyle(
                    color: error,
                    fontSize: 13,
                    height: 1,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
            ),
          ),
        ),
        Flexible(child: child),
      ],
    );
  }
}
