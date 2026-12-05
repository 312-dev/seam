// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:collection/collection.dart';
import 'package:fluffychat/config/themes.dart';
import 'package:fluffychat/pages/chat/events/edit_history_stack.dart';
import 'package:fluffychat/pages/chat/events/liftable_bubble.dart';
import 'package:fluffychat/pages/chat/events/message.dart';
import 'package:fluffychat/pages/chat/events/pending_media_tile.dart';
import 'package:fluffychat/pages/chat/events/state_event_group.dart';
import 'package:fluffychat/pages/chat/events/timeline_slot.dart';
import 'package:fluffychat/utils/bridge_send_status.dart';
import 'package:fluffychat/utils/chat_visibility.dart';
import 'package:fluffychat/utils/matrix_sdk_extensions/filtered_timeline_extension.dart';
import 'package:fluffychat/utils/merged_contacts/network_colors.dart';
import 'package:material_ui/material_ui.dart';
import 'package:matrix/matrix.dart';

/// The events of a timeline as a list shows them, newest first: those
/// visible in the app, the key each is built under, and the user's newest
/// message. The chat and the read-only histories (the compose screen's
/// and the chat list's peek) list the same events this way.
class TimelineEntries {
  final Timeline timeline;
  final List<Event> events;

  /// Each event's index by its key (see [keyOf]), for a list's
  /// `findChildIndexCallback`.
  final Map<String, int> indexByKey;

  /// The user's newest message, which shows under its bubble that it was
  /// sent and, in a group, who has read it.
  final Event? newestOwnEvent;

  /// Whether the user deleted the chat's earlier messages for themselves
  /// and the timeline reached that point: [events] stop there, the list
  /// says so in place of loading more, and asks for no older history.
  final bool earlierDeleted;

  /// The user's messages here that the room's bridge reported as not
  /// delivered (see [BridgeSendFailures]).
  final BridgeSendFailures bridgeFailures;

  TimelineEntries._(
    this.timeline,
    this.events, {
    this.earlierDeleted = false,
    this.bridgeFailures = BridgeSendFailures.none,
  }) : indexByKey = {
         for (var i = 0; i < events.length; i++) keyOf(events[i]): i,
       },
       newestOwnEvent = events.firstWhereOrNull(
         (event) =>
             event.senderId == event.room.client.userID &&
             {EventTypes.Message, EventTypes.Sticker}.contains(event.type),
       );

  /// The events of [timeline] visible in the app, in the thread [threadId]
  /// when given, and after the point the user deleted the chat for
  /// themselves, if they did (see [clearedCut]). A bridge's notice about a
  /// message that shows as failed is left out (see [bridgeFailures]).
  factory TimelineEntries.of(Timeline timeline, {String? threadId}) {
    final cleared = clearedCut(timeline.events);
    final failures = BridgeSendFailures.of(cleared.events);
    return TimelineEntries._(
      timeline,
      cleared.events
          .filterByVisibleInGui(threadId: threadId)
          .where((event) => !failures.hides(event))
          .toList(),
      earlierDeleted: cleared.cut,
      bridgeFailures: failures,
    );
  }

  /// The key an event's entry is built under: its transaction ID while it
  /// has one (the user's own messages), so it keeps its element once the
  /// server names it.
  static String keyOf(Event event) => event.transactionId ?? event.eventId;
}

/// What the reader of a timeline can do with its events, asked as each
/// entry builds. The chat answers for its controller; a read-only history
/// has none, so nothing in it can be selected, replied to or marked read.
abstract interface class TimelineInteraction {
  Set<String> get bigEmojis;

  bool animatesIn(Event event);
  bool highlights(Event event);
  bool timeRevealed(Event event);
  bool showsReadMarker(Event event);
  bool isSelected(Event event);
  bool isSingleSelected(Event event);

  /// The key the "New messages" divider is built with.
  Key? get readMarkerKey;

  /// Whether any message is selected: each message then shows its check,
  /// which a tap toggles, and a long press on a bubble opens no menu.
  bool get selecting;
  bool get hideReactionPicker;

  void onSelect(Event event);
  void onToggleTime(Event event);

  /// The ID of the edited message whose earlier versions are unfolded, if
  /// any. The rest of the timeline dims while one is.
  String? get editHistoryEventId;

  /// Unfolds the earlier versions of [event], or, with null, folds them.
  void onEditHistory(Event? event);

  /// Opens the options for an own message that failed to send.
  void onFailedOptions(Event event);

  /// The network an own message was sent through in a chat linked across
  /// networks, or null in a chat with one network.
  String? failedNetworkName(Event event);

  /// Opens the menu of [event], whose [bubble] it lifts over the chat;
  /// [byKeyboard] when the keyboard opened it.
  void onContextMenu(
    Event event,
    LiftableBubbleState bubble, {
    bool byKeyboard = false,
  });
  void onInfo(Event event);
  void onSwipe(Event event);
  void onMention(Event event);
  void onEdit();
  void scrollToEventId(String eventId);

  /// Opens a thread, or null inside one.
  void Function(String eventId)? get enterThread;
}

/// One entry of a timeline list: the event at [index] of [entries] drawn
/// as a message, or, for a run of system events, the folded group at the
/// run's newest event and nothing at its others, with a date separator
/// above where the conversation paused. The user's own bubbles take their
/// network's colour ([NetworkColors.bubbleColorOf]).
///
/// With [interaction] null the entry is read-only: its bubbles take no
/// input, and folded runs unfold on a tap only with [unfoldGroups].
class TimelineEntry extends StatelessWidget {
  final TimelineEntries entries;
  final int index;
  final TimelineInteraction? interaction;

  /// The runs of system events unfolded, by their oldest event's ID, kept
  /// by the list so they stay open while scrolled away.
  final Set<String> expandedStateGroups;
  final bool unfoldGroups;
  final bool wallpaperMode;

  /// Shown beside a message's time, such as its network in a merged chat.
  final Widget? Function(Event event, Event? older)? networkBadge;

  const TimelineEntry({
    required this.entries,
    required this.index,
    required this.expandedStateGroups,
    this.interaction,
    this.unfoldGroups = true,
    this.wallpaperMode = false,
    this.networkBadge,
    super.key,
  });

  @override
  Widget build(BuildContext context) {
    final events = entries.events;
    final i = index;
    final event = events[i];
    final slot = TimelineSlot.at(events, i);
    if (!slot.drawn) return const SizedBox.shrink();
    final interaction = this.interaction;
    final nextEvent = i + 1 < events.length ? events[i + 1] : null;
    final previousEvent = i > 0 ? events[i - 1] : null;
    // Whether the message above shows a line under its bubble, which keeps
    // the two bubbles apart when one sender wrote both. Worked out from the
    // same state that message is built from.
    final upperShowsStatusLine =
        nextEvent != null &&
        nextEvent.senderId == event.senderId &&
        {EventTypes.Message, EventTypes.Sticker}.contains(nextEvent.type) &&
        Message.showsStatusLine(
          event: nextEvent,
          timeline: entries.timeline,
          ownMessage: nextEvent.senderId == event.room.client.userID,
          reduceMotion: MediaQuery.disableAnimationsOf(context),
          selected: interaction?.isSelected(nextEvent) ?? false,
          timeRevealed: interaction?.timeRevealed(nextEvent) ?? false,
          showDeliveryStatus:
              interaction != null &&
              identical(nextEvent, entries.newestOwnEvent),
          hasNetworkBadge:
              networkBadge?.call(
                nextEvent,
                i + 2 < events.length ? events[i + 2] : null,
              ) !=
              null,
          editHistoryOpen:
              interaction != null &&
              interaction.editHistoryEventId == nextEvent.eventId,
          bridgeFailed: entries.bridgeFailures.of(nextEvent) != null,
        );
    final stateRun = slot.stateRun;
    final Widget body;
    if (stateRun != null) {
      final expanded = expandedStateGroups;
      final id = stateRun.first.eventId;
      body = IgnorePointer(
        ignoring: interaction == null && !unfoldGroups,
        child: StateEventGroup(
          key: ValueKey('state-group-$id'),
          run: stateRun,
          expanded: expanded.contains(id),
          onExpandedChanged: (open) =>
              open ? expanded.add(id) : expanded.remove(id),
        ),
      );
    } else {
      Widget buildMessage() => Message(
        event,
        bigEmojis: interaction?.bigEmojis ?? const {},
        animateIn: interaction?.animatesIn(event) ?? false,
        onSwipe: () => interaction?.onSwipe(event),
        onInfoTab: (event) => interaction?.onInfo(event),
        onMention: () => interaction?.onMention(event),
        highlightMarker: interaction?.highlights(event) ?? false,
        onSelect: (event) => interaction?.onSelect(event),
        onToggleTime: interaction?.onToggleTime,
        onFailedOptions: interaction?.onFailedOptions,
        failedNetworkName: event.status == EventStatus.error
            ? interaction?.failedNetworkName(event)
            : null,
        bridgeFailure: entries.bridgeFailures.of(event),
        showDeliveryStatus:
            interaction != null && identical(event, entries.newestOwnEvent),
        timeRevealed: interaction?.timeRevealed(event) ?? false,
        editHistoryOpen:
            interaction != null &&
            interaction.editHistoryEventId == event.eventId,
        onEditHistory: interaction?.onEditHistory,
        onContextMenu: interaction?.onContextMenu,
        scrollToEventId: (id) => interaction?.scrollToEventId(id),
        longPressSelect: interaction?.selecting ?? false,
        selected: interaction?.isSelected(event) ?? false,
        singleSelected: interaction?.isSingleSelected(event) ?? false,
        hideReactionPicker: interaction?.hideReactionPicker ?? true,
        onEdit: () => interaction?.onEdit(),
        timeline: entries.timeline,
        displayReadMarker:
            i > 0 && (interaction?.showsReadMarker(event) ?? false),
        readMarkerKey: interaction?.readMarkerKey,
        nextEvent: nextEvent,
        previousEvent: previousEvent,
        upperShowsStatusLine: upperShowsStatusLine,
        wallpaperMode: wallpaperMode,
        networkBadge: networkBadge?.call(event, nextEvent),
        networkColor: NetworkColors.bubbleColorOf(event.room),
        enterThread: interaction?.enterThread,
      );
      // A bridge's placeholder for an attachment is rebuilt when it has been
      // waited for long enough to show as not arrived.
      final message = event.messageType == MessageTypes.Notice
          ? PendingTimeoutBuilder(
              event: event,
              timeline: entries.timeline,
              builder: buildMessage,
            )
          : buildMessage();
      // Read-only, so nothing in a bubble reacts to a tap.
      // The message is always the second child of a column, edited or not,
      // so an edit arriving (a bridge's placeholder becoming its photo)
      // keeps the message mounted and its swap animation plays.
      body = interaction == null
          ? IgnorePointer(child: message)
          : Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                // An edited message can unfold its earlier versions above it.
                if (!event.hasAggregatedEvents(
                  entries.timeline,
                  RelationshipTypes.edit,
                ))
                  const SizedBox.shrink()
                else
                  EditHistoryStack(
                    key: ValueKey(
                      'edit-history-${TimelineEntries.keyOf(event)}',
                    ),
                    event: event,
                    timeline: entries.timeline,
                    open: interaction.editHistoryEventId == event.eventId,
                    versionBuilder: (context, version, label) => IgnorePointer(
                      child: Message(
                        version.event,
                        key: ValueKey(version.event.eventId),
                        bigEmojis: interaction.bigEmojis,
                        onSelect: (_) {},
                        onInfoTab: (_) {},
                        scrollToEventId: (_) {},
                        onSwipe: () {},
                        onMention: () {},
                        onEdit: () {},
                        enterThread: null,
                        singleSelected: false,
                        hideReactionPicker: true,
                        timeline: entries.timeline,
                        wallpaperMode: wallpaperMode,
                        networkColor: NetworkColors.bubbleColorOf(event.room),
                        versionLabel: label,
                      ),
                    ),
                  ),
                message,
              ],
            );
    }
    final column = Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (slot.displayDate)
          TimelineDateSeparator(slot.separatorTime)
        else if (slot.displayPause)
          PauseTimeSeparator(
            event.originServerTs,
            timeShownBelow: interaction?.timeRevealed(event) ?? false,
          ),
        body,
      ],
    );
    // While a message's versions are unfolded the rest of the timeline
    // dims, and a tap on it folds them again.
    final unfolded = interaction?.editHistoryEventId;
    if (interaction == null) return column;
    return GestureDetector(
      behavior: unfolded == null
          ? HitTestBehavior.deferToChild
          : HitTestBehavior.opaque,
      onTap: unfolded == null || unfolded == event.eventId
          ? null
          : () => interaction.onEditHistory(null),
      child: AbsorbPointer(
        absorbing: unfolded != null && unfolded != event.eventId,
        child: AnimatedOpacity(
          opacity: unfolded == null || unfolded == event.eventId ? 1 : 0.25,
          duration: FluffyThemes.animationDuration,
          curve: FluffyThemes.animationCurve,
          child: column,
        ),
      ),
    );
  }
}
