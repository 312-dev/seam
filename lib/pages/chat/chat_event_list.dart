// SPDX-FileCopyrightText: 2019-Present Christian Kußowski
// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:collection/collection.dart';
import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:fluffychat/config/setting_keys.dart';
import 'package:fluffychat/config/themes.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pages/chat/chat.dart';
import 'package:fluffychat/pages/chat/chat_invite_preview.dart';
import 'package:fluffychat/pages/chat/chat_keyline.dart';
import 'package:fluffychat/pages/chat/encryption_info.dart';
import 'package:fluffychat/pages/chat/events/liftable_bubble.dart';
import 'package:fluffychat/pages/chat/events/message.dart';
import 'package:fluffychat/pages/chat/events/message_reactions.dart';
import 'package:fluffychat/pages/chat/events/state_message.dart';
import 'package:fluffychat/pages/chat/events/timeline_entry.dart';
import 'package:fluffychat/pages/chat/merged_network_menu.dart';
import 'package:fluffychat/pages/chat/message_context_menu.dart';
import 'package:fluffychat/pages/chat/typing_indicators.dart';
import 'package:fluffychat/utils/account_config.dart';
import 'package:fluffychat/utils/matrix_sdk_extensions/matrix_locals.dart';
import 'package:fluffychat/utils/platform_infos.dart';
import 'package:flutter/rendering.dart';
import 'package:material_ui/material_ui.dart';
import 'package:matrix/matrix.dart';
import 'package:scroll_to_index/scroll_to_index.dart';

class ChatEventList extends StatelessWidget {
  final ChatController controller;

  const ChatEventList({super.key, required this.controller});

  @override
  Widget build(BuildContext context) {
    final timeline = controller.timeline;

    if (controller.room.membership == .invite) {
      return ChatInvitePreview(room: controller.room);
    }

    if (timeline == null) {
      return const Center(child: CupertinoActivityIndicator());
    }

    // The rows pad themselves by Message.rowInset; the list brings their
    // bubbles, avatars and lines in to the header's keyline.
    final keyline = ChatKeyline.of(context);

    final entries = TimelineEntries.of(
      timeline,
      threadId: controller.activeThreadId,
    );
    final events = entries.events;
    final interaction = _ChatTimelineInteraction(controller);

    // In a merged contact's chat a message names its network when it is on
    // another network than the message before it.
    final networks = controller.isMerged
        ? {
            for (final network
                in controller.mergedNetworks(MatrixLocals(L10n.of(context))) ??
                    const <MergedNetwork>[])
              network.room.id: network,
          }
        : const <String, MergedNetwork>{};
    final colorByNetwork = AppSettings.networkBubbleColors.value;

    final hasWallpaper =
        controller.room.client.applicationAccountConfig.wallpaperUrl != null;

    final topPadding = 8 + MediaQuery.paddingOf(context).top;
    final defaultInputBarHeight =
        72.0 + (FluffyThemes.isColumnMode(context) ? 16.0 : 0.0);

    final horizontalLeft = keyline.left - Message.rowInset;
    final horizontalRight = keyline.right - Message.rowInset;

    // Without the split event in the list (e.g. in a thread) there is no split:
    final splitEventIndex = entries.indexByKey[controller.futureSplitKey];
    final splitIndex = splitEventIndex ?? 0;
    const centerKey = ValueKey('chat_event_list_center');

    // The message at [i], or a run of system events folded at its newest
    // event, keyed with the same value as the key map above so that
    // findChildIndexCallback finds it.
    Widget buildEntry(int i) {
      final event = events[i];
      return AutoScrollTag(
        key: ValueKey(TimelineEntries.keyOf(event)),
        index: i,
        controller: controller.scrollController,
        child: TimelineEntry(
          entries: entries,
          index: i,
          interaction: interaction,
          expandedStateGroups: controller.expandedStateGroups,
          wallpaperMode: hasWallpaper,
          // The bubble's color already names the network when colors by
          // network are on.
          networkBadge: networks.isEmpty || colorByNetwork
              ? null
              : (event, older) => older?.roomId == event.roomId
                    ? null
                    : _NetworkBadge(networks[event.roomId]),
        ),
      );
    }

    // A drag or wheel on the timeline makes the reading position the
    // user's: the chat stops holding the read marker where it landed.
    return NotificationListener<UserScrollNotification>(
      onNotification: (notification) {
        if (notification.direction != ScrollDirection.idle) {
          controller.releaseReadMarker();
        }
        return false;
      },
      // Reaction chips, assist chips or a status line opening or closing
      // under a bubble at the bottom of the chat keep it at the bottom
      // (see ChatController.belowBubbleChanged).
      child: NotificationListener<BelowBubbleChanged>(
        onNotification: (_) {
          controller.belowBubbleChanged();
          return true;
        },
        child: SelectionArea(
          child: _ChatTextScale(
            // Four slivers: the footer, the events newer than the split
            // (see ChatController.futureSplitKey), the events from the split
            // on, and the history button. Without a split the footer is the
            // center and the list lays out as one reversed list.
            child: CustomScrollView(
              reverse: true,
              center: splitEventIndex == null
                  ? controller.footerSliverKey
                  : centerKey,
              controller: controller.scrollController,
              keyboardDismissBehavior: PlatformInfos.isIOS
                  ? ScrollViewKeyboardDismissBehavior.onDrag
                  : ScrollViewKeyboardDismissBehavior.manual,
              slivers: [
                // Footer to display the typing indicator. Only its padding
                // listens to the composer height, which changes on every
                // frame of its animations.
                ValueListenableBuilder<double?>(
                  key: controller.footerSliverKey,
                  valueListenable: controller.inputBarHeight,
                  builder: (context, inputBarHeight, footer) => SliverPadding(
                    padding: EdgeInsets.only(
                      bottom: 8.0 + (inputBarHeight ?? defaultInputBarHeight),
                      left: horizontalLeft,
                      right: horizontalRight,
                    ),
                    sliver: footer,
                  ),
                  // Only request newer events once the footer is in view:
                  child: SliverLayoutBuilder(
                    builder: (context, constraints) {
                      if (timeline.canRequestFuture &&
                          !timeline.isRequestingFuture &&
                          constraints.remainingCacheExtent > 0) {
                        WidgetsBinding.instance.addPostFrameCallback(
                          (_) => controller.requestFuture(),
                        );
                      }
                      return SliverToBoxAdapter(
                        child: timeline.canRequestFuture
                            ? Center(
                                child: TextButton.icon(
                                  onPressed: timeline.isRequestingFuture
                                      ? null
                                      : controller.requestFuture,
                                  icon: timeline.isRequestingFuture
                                      ? CircularProgressIndicator.adaptive(
                                          strokeWidth: 2,
                                        )
                                      : const Icon(
                                          Icons.arrow_downward_outlined,
                                        ),
                                  label: Text(L10n.of(context).loadMore),
                                ),
                              )
                            : Column(
                                mainAxisSize: .min,
                                children: [
                                  TypingIndicators(controller),
                                  EncryptionInfo(room: controller.room),
                                ],
                              ),
                      );
                    },
                  ),
                ),
                // Events newer than the split, laid out from the center
                // downwards so that newly loaded events are appended at the
                // end:
                SliverPadding(
                  padding: EdgeInsets.only(
                    left: horizontalLeft,
                    right: horizontalRight,
                  ),
                  sliver: SliverList(
                    delegate: SliverChildBuilderDelegate(
                      (context, i) => buildEntry(splitIndex - 1 - i),
                      childCount: splitIndex,
                      findChildIndexCallback: (key) {
                        final i = controller.findChildIndexCallback(
                          key,
                          entries.indexByKey,
                        );
                        return i == null || i >= splitIndex
                            ? null
                            : splitIndex - 1 - i;
                      },
                    ),
                  ),
                ),
                SliverPadding(
                  key: centerKey,
                  padding: EdgeInsets.only(
                    left: horizontalLeft,
                    right: horizontalRight,
                  ),
                  sliver: SliverList(
                    delegate: SliverChildBuilderDelegate(
                      (context, i) => buildEntry(splitIndex + i),
                      childCount: events.length - splitIndex,
                      findChildIndexCallback: (key) {
                        final i = controller.findChildIndexCallback(
                          key,
                          entries.indexByKey,
                        );
                        return i == null || i < splitIndex
                            ? null
                            : i - splitIndex;
                      },
                    ),
                  ),
                ),
                // Request history button or progress indicator:
                SliverPadding(
                  padding: EdgeInsets.only(
                    top: topPadding,
                    left: horizontalLeft,
                    right: horizontalRight,
                  ),
                  sliver:
                      entries.earlierDeleted &&
                          controller.activeThreadId == null
                      // The user deleted what came before for themselves:
                      // say so, and load nothing older.
                      ? SliverToBoxAdapter(
                          child: EarlierMessagesDeleted(
                            key: const ValueKey('earlier-messages-deleted'),
                          ),
                        )
                      // Only request more events once the button is in view:
                      : SliverLayoutBuilder(
                          builder: (context, constraints) {
                            final canLoad =
                                controller.activeThreadId == null &&
                                timeline.canRequestHistory;
                            if (canLoad &&
                                !timeline.isRequestingHistory &&
                                constraints.remainingCacheExtent > 0) {
                              WidgetsBinding.instance.addPostFrameCallback(
                                controller.requestHistory,
                              );
                            }
                            return SliverToBoxAdapter(
                              child: !canLoad
                                  ? const SizedBox.shrink()
                                  : Center(
                                      child: TextButton.icon(
                                        onPressed: timeline.isRequestingHistory
                                            ? null
                                            : controller.requestHistory,
                                        icon: timeline.isRequestingHistory
                                            ? CircularProgressIndicator.adaptive(
                                                strokeWidth: 2,
                                              )
                                            : const Icon(
                                                Icons.arrow_upward_outlined,
                                              ),
                                        label: Text(L10n.of(context).loadMore),
                                      ),
                                    ),
                            );
                          },
                        ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Applies the chat font size setting to the timeline.
///
/// Copying the whole [MediaQueryData] depends on all of it, keyboard insets
/// included. Doing that here rather than in [ChatEventList] means a keyboard
/// animation rebuilds only this widget, and the timeline passed in as
/// [child] is reused as is.
class _ChatTextScale extends StatelessWidget {
  final Widget child;

  const _ChatTextScale({required this.child});

  @override
  Widget build(BuildContext context) => MediaQuery(
    data: MediaQuery.of(
      context,
    ).copyWith(textScaler: TextScaler.linear(AppSettings.fontSizeFactor.value)),
    child: child,
  );
}

/// The network a message in a merged contact's chat came over: its icon and
/// name, small, beside the message's time.
class _NetworkBadge extends StatelessWidget {
  final MergedNetwork? network;

  const _NetworkBadge(this.network);

  @override
  Widget build(BuildContext context) {
    final network = this.network;
    if (network == null) return const SizedBox.shrink();
    final color = Theme.of(context).colorScheme.onSurfaceVariant;
    return Padding(
      padding: const EdgeInsets.only(left: 4),
      child: Text(network.name, style: TextStyle(fontSize: 11, color: color)),
    );
  }
}

/// The chat's answers to what its reader can do with a message, read from
/// [controller] as each entry builds.
class _ChatTimelineInteraction implements TimelineInteraction {
  final ChatController controller;

  const _ChatTimelineInteraction(this.controller);

  @override
  Set<String> get bigEmojis => controller.bigEmojis;

  @override
  bool animatesIn(Event event) =>
      TimelineEntries.keyOf(event) == controller.animateInEventId;

  @override
  bool highlights(Event event) =>
      controller.scrollToEventIdMarker == event.eventId;

  @override
  bool timeRevealed(Event event) =>
      controller.timeRevealedEventId == event.eventId;

  @override
  bool showsReadMarker(Event event) =>
      controller.readMarkerEventId == event.eventId;

  @override
  bool isSelected(Event event) =>
      controller.selectedEvents.any((e) => e.eventId == event.eventId);

  @override
  bool isSingleSelected(Event event) =>
      controller.selectedEvents.singleOrNull?.eventId == event.eventId;

  @override
  Key get readMarkerKey => controller.readMarkerKey;

  @override
  bool get selecting => controller.selectedEvents.isNotEmpty;

  @override
  bool get hideReactionPicker => controller.messageMenuOpen;

  @override
  void onSelect(Event event) => controller.onSelectMessage(event);

  @override
  void onFailedOptions(Event event) => controller.showFailedSendOptions(event);

  @override
  String? failedNetworkName(Event event) => controller.networkNameOf(event);

  @override
  void onToggleTime(Event event) => controller.toggleMessageTime(event);

  @override
  String? get editHistoryEventId => controller.editHistoryEventId;

  @override
  void onEditHistory(Event? event) => controller.showEditHistory(event);

  @override
  void onContextMenu(
    Event event,
    LiftableBubbleState bubble, {
    bool byKeyboard = false,
  }) =>
      showMessageContextMenu(controller, event, bubble, byKeyboard: byKeyboard);

  @override
  void onInfo(Event event) => controller.showEventInfo(event);

  @override
  void onSwipe(Event event) => controller.replyAction(replyTo: event);

  @override
  void onMention(Event event) => controller.sendController.text +=
      '${event.senderFromMemoryOrFallback.mention} ';

  @override
  void onEdit() => controller.editSelectedEventAction();

  @override
  void scrollToEventId(String eventId) => controller.scrollToEventId(eventId);

  @override
  void Function(String eventId)? get enterThread =>
      controller.activeThreadId == null ? controller.enterThread : null;
}
