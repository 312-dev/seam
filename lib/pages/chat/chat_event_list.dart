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
import 'package:fluffychat/utils/matrix_sdk_extensions/filtered_timeline_extension.dart';
import 'package:fluffychat/utils/matrix_sdk_extensions/matrix_locals.dart';
import 'package:fluffychat/utils/platform_infos.dart';
import 'package:fluffychat/utils/room_kind.dart';
import 'package:fluffychat/widgets/avatar.dart';
import 'package:fluffychat/widgets/mxc_image_viewer.dart';
import 'package:flutter/rendering.dart';
import 'package:material_ui/material_ui.dart';
import 'package:matrix/matrix.dart';
import 'package:scroll_to_index/scroll_to_index.dart';

import '../../config/app_config.dart';

class ChatEventList extends StatelessWidget {
  final ChatController controller;

  const ChatEventList({super.key, required this.controller});

  @override
  Widget build(BuildContext context) {
    final timeline = controller.timeline;

    if (controller.room.membership == .invite) {
      final room = controller.room;
      final inviteState = room.unsafeGetUserFromMemoryOrFallback(
        room.client.userID!,
      );
      final sender = room
          .unsafeGetUserFromMemoryOrFallback(inviteState.senderId)
          .calcDisplayname();
      final nameOrAlias = room.name.isNotEmpty
          ? room.name
          : room.canonicalAlias.isNotEmpty
          ? room.canonicalAlias
          : null;
      final roomAvatar = room.chatAvatar;

      return Center(
        child: Container(
          padding: const EdgeInsets.all(32.0),
          alignment: .center,
          constraints: BoxConstraints(maxWidth: 320),
          child: Column(
            mainAxisAlignment: .center,
            crossAxisAlignment: .center,
            spacing: 16,
            children: [
              Avatar(
                mxContent: roomAvatar,
                name: room.chatDisplayname(),
                size: Avatar.defaultSize * 2.5,
                onTap: roomAvatar != null
                    ? () => showDialog(
                        context: context,
                        builder: (_) => MxcImageViewer(roomAvatar),
                      )
                    : null,
                borderRadius: room.isSpace
                    ? BorderRadius.circular(AppConfig.spaceBorderRadius * 2.5)
                    : null,
              ),
              Text(
                nameOrAlias == null
                    ? L10n.of(context).youInvitedBy(sender)
                    : room.isSpace
                    ? L10n.of(
                        context,
                      ).senderHasInvitedYouToTheSpace(sender, nameOrAlias)
                    : L10n.of(
                        context,
                      ).senderHasInvitedYouToTheChat(sender, nameOrAlias),
                textAlign: .center,
              ),
            ],
          ),
        ),
      );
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
            // The same layout ListView.custom builds from a delegate and padding,
            // spelled out so that only the padding listens to the composer
            // height, which changes on every frame of its animations.
            child: CustomScrollView(
              reverse: true,
              controller: controller.scrollController,
              keyboardDismissBehavior: PlatformInfos.isIOS
                  ? ScrollViewKeyboardDismissBehavior.onDrag
                  : ScrollViewKeyboardDismissBehavior.manual,
              slivers: [
                ValueListenableBuilder<double?>(
                  valueListenable: controller.inputBarHeight,
                  builder: (context, inputBarHeight, list) => SliverPadding(
                    padding: EdgeInsets.only(
                      top: topPadding,
                      bottom: 8.0 + (inputBarHeight ?? defaultInputBarHeight),
                      left: keyline.left - Message.rowInset,
                      right: keyline.right - Message.rowInset,
                    ),
                    sliver: list,
                  ),
                  child: SliverList(
                    delegate: SliverChildBuilderDelegate(
                      (BuildContext context, int i) {
                        // Footer to display the typing indicator:
                        if (i == 0) {
                          if (timeline.canRequestFuture) {
                            return Center(
                              child: TextButton.icon(
                                onPressed: timeline.isRequestingFuture
                                    ? null
                                    : controller.requestFuture,
                                icon: timeline.isRequestingFuture
                                    ? CircularProgressIndicator.adaptive(
                                        strokeWidth: 2,
                                      )
                                    : const Icon(Icons.arrow_downward_outlined),
                                label: Text(L10n.of(context).loadMore),
                              ),
                            );
                          }
                          return Column(
                            mainAxisSize: .min,
                            children: [
                              TypingIndicators(controller),
                              EncryptionInfo(room: controller.room),
                            ],
                          );
                        }

                        // Request history button or progress indicator:
                        if (i == events.length + 1) {
                          // The user deleted what came before for
                          // themselves: say so, and load nothing older.
                          if (entries.earlierDeleted &&
                              controller.activeThreadId == null) {
                            return EarlierMessagesDeleted(
                              key: const ValueKey('earlier-messages-deleted'),
                            );
                          }
                          if (controller.activeThreadId != null ||
                              !timeline.canRequestHistory) {
                            return const SizedBox.shrink();
                          }
                          return Builder(
                            builder: (context) {
                              final visibleIndex = timeline.events
                                  .lastIndexWhere(
                                    (event) =>
                                        !event.isCollapsedState &&
                                        event.isVisibleInGui,
                                  );
                              if (visibleIndex > timeline.events.length - 50) {
                                WidgetsBinding.instance.addPostFrameCallback(
                                  controller.requestHistory,
                                );
                              }
                              return Center(
                                child: TextButton.icon(
                                  onPressed: timeline.isRequestingHistory
                                      ? null
                                      : controller.requestHistory,
                                  icon: timeline.isRequestingHistory
                                      ? CircularProgressIndicator.adaptive(
                                          strokeWidth: 2,
                                        )
                                      : const Icon(Icons.arrow_upward_outlined),
                                  label: Text(L10n.of(context).loadMore),
                                ),
                              );
                            },
                          );
                        }
                        i--;

                        // The message at this index, or a run of system
                        // events folded at its newest event, keyed with the
                        // same value as the key map above so that
                        // findChildIndexCallback finds it.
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
                            // The bubble's color already names the network
                            // when colors by network are on.
                            networkBadge: networks.isEmpty || colorByNetwork
                                ? null
                                : (event, older) =>
                                      older?.roomId == event.roomId
                                      ? null
                                      : _NetworkBadge(networks[event.roomId]),
                          ),
                        );
                      },
                      childCount: events.length + 2,
                      findChildIndexCallback: (key) => controller
                          .findChildIndexCallback(key, entries.indexByKey),
                    ),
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
