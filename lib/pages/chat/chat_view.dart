// SPDX-FileCopyrightText: 2019-Present Christian Kußowski
// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:math';
import 'dart:ui' as ui;

import 'package:desktop_drop/desktop_drop.dart';
import 'package:fluffychat/config/setting_keys.dart';
import 'package:fluffychat/config/themes.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pages/chat/chat.dart';
import 'package:fluffychat/pages/chat/chat_app_bar_list_tile.dart';
import 'package:fluffychat/pages/chat/chat_app_bar_title.dart';
import 'package:fluffychat/pages/chat/chat_event_list.dart';
import 'package:fluffychat/pages/chat/chat_keyline.dart';
import 'package:fluffychat/pages/chat/effects/screen_effect_host.dart';
import 'package:fluffychat/pages/chat/pinned_events.dart';
import 'package:fluffychat/utils/account_config.dart';
import 'package:fluffychat/utils/android_bubble.dart';
import 'package:fluffychat/utils/edited_mark.dart';
import 'package:fluffychat/utils/matrix_sdk_extensions/event_extension.dart';
import 'package:fluffychat/utils/room_features.dart';
import 'package:fluffychat/utils/room_kind.dart';
import 'package:fluffychat/widgets/chat_settings_popup_menu.dart';
import 'package:fluffychat/widgets/group_avatar.dart';
import 'package:fluffychat/widgets/group_online_status_scope.dart';
import 'package:fluffychat/widgets/matrix.dart';
import 'package:fluffychat/widgets/menu_row.dart';
import 'package:fluffychat/widgets/mxc_image.dart';
import 'package:fluffychat/widgets/terms_acceptance_views.dart';
import 'package:flutter/rendering.dart';
import 'package:material_ui/material_ui.dart';
import 'package:matrix/matrix.dart';

import 'attachment_panel.dart';
import 'chat_emoji_picker.dart';
import 'chat_input_row.dart';

enum _EventContextAction { info, editHistory, report, block }

class ChatView extends StatelessWidget {
  final ChatController controller;

  const ChatView(this.controller, {super.key});

  /// [chat] with the online status of its people, for its header and its
  /// messages: a group's, or of all the groups linked in one conversation.
  /// A conversation's page rebuilds when groups are linked to it or unlinked.
  Widget _groupOnlineStatus(Widget chat) {
    final contact = controller.mergedContact;
    final linked = contact != null && controller.isMerged;
    return GroupOnlineStatusScope(
      client: controller.room.client,
      rooms: linked
          ? [if (contact.isGroup) ...contact.rooms]
          : [if (controller.room.isGroupChat) controller.room],
      // The header of a group that is not linked names all its members,
      // however many. Other groups need theirs for the status alone.
      maxMembers: contact == null ? null : GroupAvatar.maxLoadedMembers,
      child: chat,
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    final bottomSheetPadding = FluffyThemes.isColumnMode(context) ? 16.0 : 8.0;
    // The open attachment panel runs to the bottom edge of the screen, behind
    // the gesture bar or navigation buttons, and keeps its own content above
    // them; otherwise the composer stays above that inset.
    final panelOpen =
        controller.showAttachmentPanel && !controller.usesAttachMenu(context);
    final bottomInset = MediaQuery.paddingOf(context).bottom;
    final scrollUpBannerEventId = controller.scrollUpBannerEventId;

    final accountConfig = Matrix.of(context).client.applicationAccountConfig;
    // In the share sheet its header stands in for the app bar.
    final sheet = controller.widget.sheet;

    return PopScope(
      canPop:
          controller.selectedEvents.isEmpty &&
          !controller.showEmojiPicker &&
          !panelOpen &&
          controller.activeThreadId == null,
      onPopInvokedWithResult: (pop, _) async {
        if (pop) return;
        if (controller.selectedEvents.isNotEmpty) {
          controller.clearSelectedEvents();
        } else if (controller.showEmojiPicker) {
          controller.emojiPickerAction();
        } else if (panelOpen) {
          controller.closeAttachmentPanel();
        } else if (controller.activeThreadId != null) {
          controller.closeThread();
        }
      },
      child: StreamBuilder(
        stream: controller.roomStateUpdates,
        builder: (context, snapshot) => FutureBuilder(
          future: controller.loadTimelineFuture,
          builder: (BuildContext context, snapshot) {
            var appbarBottomHeight = 0.0;
            final activeThreadId = controller.activeThreadId;
            if (activeThreadId != null) {
              appbarBottomHeight += ChatAppBarListTile.fixedHeight;
            }
            if (controller.room.pinnedEventIds.isNotEmpty &&
                activeThreadId == null) {
              appbarBottomHeight += ChatAppBarListTile.fixedHeight;
            }
            if (scrollUpBannerEventId != null && activeThreadId == null) {
              appbarBottomHeight += ChatAppBarListTile.fixedHeight;
            }
            // The scroll down button comes and goes with [scrolledUp] at the
            // start and end of a scroll. Only the Scaffold rebuilds for it;
            // the body, timeline included, is handed through unchanged.
            final chat = ValueListenableBuilder<bool>(
              valueListenable: controller.scrolledUp,
              builder: (context, _, body) => Scaffold(
                key: Key('chat_page'),
                extendBodyBehindAppBar: true,
                appBar: sheet != null
                    ? null
                    : AppBar(
                        actionsIconTheme: IconThemeData(
                          color: controller.selectedEvents.isEmpty
                              ? null
                              : theme.colorScheme.onTertiaryContainer,
                        ),
                        backgroundColor: controller.selectedEvents.isEmpty
                            ? controller.activeThreadId != null
                                  ? theme.colorScheme.secondaryContainer
                                  : theme.colorScheme.surface
                            : theme.colorScheme.tertiaryContainer,
                        automaticallyImplyLeading: false,
                        leading: controller.selectMode
                            ? IconButton(
                                icon: const Icon(Icons.close),
                                onPressed: controller.clearSelectedEvents,
                                tooltip: L10n.of(context).close,
                                color: theme.colorScheme.onTertiaryContainer,
                              )
                            : activeThreadId != null
                            ? IconButton(
                                icon: const Icon(Icons.close),
                                onPressed: controller.closeThread,
                                tooltip: L10n.of(context).backToMainChat,
                                color: theme.colorScheme.onSecondaryContainer,
                              )
                            // A chat bubble and a chat window show only this
                            // chat, so there is nothing to go back to.
                            : !ChatKeyline.hasBackButton(context)
                            ? null
                            : const Center(child: BackButton()),
                        // Without a leading button (a chat bubble or a chat
                        // window) the title keeps the bar's usual 16 dp inset
                        // rather than touching its edge.
                        titleSpacing: FluffyThemes.isColumnMode(context)
                            ? ChatKeyline.columnTitleSpacing
                            : !controller.selectMode &&
                                  activeThreadId == null &&
                                  !ChatKeyline.hasBackButton(context)
                            ? ChatKeyline.titleSpacing
                            : 0,
                        title: ChatAppBarTitle(controller),
                        actions: [
                          if (controller.selectMode) ...[
                            if (controller.canEditSelectedEvents)
                              IconButton(
                                icon: const Icon(Icons.edit_outlined),
                                tooltip: L10n.of(context).edit,
                                onPressed: controller.editSelectedEventAction,
                              ),
                            if (controller.selectedEvents.length == 1 &&
                                controller.activeThreadId == null &&
                                controller.room.canSendDefaultMessages &&
                                RoomFeatures.of(
                                  controller.selectedEvents.single.room,
                                ).allowsThread)
                              IconButton(
                                icon: const Icon(Icons.message_outlined),
                                tooltip: L10n.of(context).replyInThread,
                                onPressed: () => controller.enterThread(
                                  controller.selectedEvents.single.eventId,
                                ),
                              ),
                            IconButton(
                              icon: const Icon(Icons.copy_outlined),
                              tooltip: L10n.of(context).copyToClipboard,
                              onPressed: controller.copyEventsAction,
                            ),
                            if (controller.canRedactSelectedEvents)
                              IconButton(
                                icon: const Icon(Icons.delete_outlined),
                                tooltip: controller.redactLabel(
                                  L10n.of(context),
                                ),
                                onPressed: controller.redactEventsAction,
                              ),
                            if (controller.canDeleteSelectedEventsForMe)
                              IconButton(
                                icon: const Icon(Icons.delete_outlined),
                                tooltip: L10n.of(context).deleteForMe,
                                onPressed: () =>
                                    controller.redactEventsAction(forMe: true),
                              ),
                            if (controller.selectedEvents.length == 1)
                              PopupMenuButton<_EventContextAction>(
                                useRootNavigator: true,
                                onSelected: (action) {
                                  switch (action) {
                                    case _EventContextAction.info:
                                      controller.showEventInfo();
                                      controller.clearSelectedEvents();
                                      break;
                                    case _EventContextAction.editHistory:
                                      controller.showEditHistory(
                                        controller.selectedEvents.single,
                                      );
                                      controller.clearSelectedEvents();
                                      break;
                                    case _EventContextAction.report:
                                      controller.reportEventAction();
                                      break;
                                    case _EventContextAction.block:
                                      controller.blockSenderAction();
                                      break;
                                  }
                                },
                                itemBuilder: (context) => [
                                  if (controller.canPinSelectedEvents)
                                    menuRow(
                                      onTap: controller.pinEvent,
                                      icon: Icons.push_pin_outlined,
                                      label: L10n.of(context).pinMessage,
                                    ),
                                  if (controller.canSaveSelectedEvent)
                                    menuRow(
                                      onTap: () => controller
                                          .selectedEvents
                                          .single
                                          .saveFileFromMenu(context),
                                      icon: Icons.download_outlined,
                                      label: L10n.of(context).saveAttachment,
                                    ),
                                  if (controller.timeline case final timeline?
                                      when controller.selectedEvents.single
                                          .showsEditedMarkIn(timeline))
                                    menuRow(
                                      value: _EventContextAction.editHistory,
                                      icon: Icons.history,
                                      label: L10n.of(context).editHistory,
                                    ),
                                  menuRow(
                                    value: _EventContextAction.info,
                                    icon: Icons.info_outlined,
                                    label: L10n.of(context).info,
                                  ),
                                  if (controller.canReportSelectedEvent)
                                    menuRow(
                                      value: _EventContextAction.report,
                                      icon: Icons.shield_outlined,
                                      label: L10n.of(context).reportMessage,
                                      destructive: true,
                                    ),
                                  if (controller.canBlockSelectedSender)
                                    menuRow(
                                      value: _EventContextAction.block,
                                      icon: Icons.block_outlined,
                                      label: L10n.of(context).blockName(
                                        controller
                                            .selectedEvents
                                            .single
                                            .senderFromMemoryOrFallback
                                            .calcDisplayname(),
                                      ),
                                      destructive: true,
                                    ),
                                ],
                              ),
                          ] else if (!controller.room.isArchived) ...[
                            if (AndroidBubble.isActive.value)
                              IconButton(
                                icon: const Icon(Icons.open_in_full),
                                tooltip: L10n.of(
                                  context,
                                ).openInApp(AppSettings.applicationName.value),
                                onPressed: AndroidBubble.openInApp,
                              ),
                            // Keeps a long name, cut short with an ellipsis, clear
                            // of the network button.
                            Padding(
                              padding: const EdgeInsets.only(left: 8),
                              child: ChatNetworkButton(controller),
                            ),
                            ChatSettingsPopupMenu(
                              controller.room,
                              true,
                              onChatDetails: controller.isMerged
                                  ? controller.openDetails
                                  : null,
                              mergedContactId: controller.isMerged
                                  ? controller.mergedContact?.id
                                  : null,
                              onOpenInNewWindow:
                                  controller.chatWindowTarget == null
                                  ? null
                                  : controller.openInNewWindow,
                            ),
                          ],
                        ],
                        bottom: PreferredSize(
                          preferredSize: Size.fromHeight(appbarBottomHeight),
                          child: Column(
                            mainAxisSize: .min,
                            children: [
                              PinnedEvents(controller),
                              if (activeThreadId != null)
                                SizedBox(
                                  height: ChatAppBarListTile.fixedHeight,
                                  child: Center(
                                    child: TextButton.icon(
                                      onPressed: () => controller
                                          .scrollToEventId(activeThreadId),
                                      icon: const Icon(Icons.message),
                                      label: Text(
                                        L10n.of(context).replyInThread,
                                      ),
                                      style: TextButton.styleFrom(
                                        foregroundColor: theme
                                            .colorScheme
                                            .onSecondaryContainer,
                                        shape: RoundedRectangleBorder(
                                          borderRadius: BorderRadius.circular(
                                            4,
                                          ),
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                              if (scrollUpBannerEventId != null &&
                                  activeThreadId == null)
                                ChatAppBarListTile(
                                  leading: IconButton(
                                    color: theme.colorScheme.onSurfaceVariant,
                                    icon: const Icon(Icons.close),
                                    tooltip: L10n.of(context).close,
                                    onPressed: () {
                                      controller.discardScrollUpBannerEventId();
                                      controller.setReadMarker();
                                    },
                                  ),
                                  title: L10n.of(context).jumpToLastReadMessage,
                                  trailing: TextButton(
                                    onPressed: () {
                                      controller.scrollToEventId(
                                        scrollUpBannerEventId,
                                      );
                                      controller.discardScrollUpBannerEventId();
                                    },
                                    child: Text(L10n.of(context).jump),
                                  ),
                                ),
                            ],
                          ),
                        ),
                      ),
                floatingActionButton:
                    controller.showScrollDownButton &&
                        controller.selectedEvents.isEmpty
                    // Sits on the top edge of the composer's area, which grows
                    // with a reply or edit bar, staged attachments and more
                    // lines of text. The Scaffold already holds the button
                    // kFloatingActionButtonMargin above the bottom inset,
                    // which the open attachment panel's height takes in too.
                    ? ValueListenableBuilder(
                        valueListenable: controller.inputBarHeight,
                        builder: (context, inputBarHeight, button) =>
                            AnimatedPadding(
                              duration: FluffyThemes.animationDuration,
                              curve: FluffyThemes.animationCurve,
                              padding: EdgeInsets.only(
                                bottom: max(
                                  0,
                                  (inputBarHeight ??
                                          (theme.appBarTheme.toolbarHeight ??
                                                  56) +
                                              kFloatingActionButtonMargin) -
                                      kFloatingActionButtonMargin -
                                      (panelOpen ? bottomInset : 0),
                                ),
                                // Its right edge in line with the user's
                                // bubbles (see ChatKeyline).
                                right: max(
                                  0,
                                  ChatKeyline.of(context).right -
                                      kFloatingActionButtonMargin,
                                ),
                              ),
                              child: button,
                            ),
                        child: FloatingActionButton(
                          onPressed: controller.scrollDown,
                          heroTag: null,
                          mini: true,
                          backgroundColor: theme.colorScheme.surface,
                          foregroundColor: theme.colorScheme.onSurface,
                          child: const Icon(Icons.arrow_downward_outlined),
                        ),
                      )
                    : null,
                body: body,
              ),
              child: DropTarget(
                onDragDone: controller.onDragDone,
                onDragEntered: controller.onDragEntered,
                onDragExited: controller.onDragExited,
                child: SafeArea(
                  top: false,
                  bottom: false,
                  child: AnimatedPadding(
                    duration: FluffyThemes.animationDuration,
                    curve: FluffyThemes.animationCurve,
                    padding: EdgeInsets.only(
                      bottom: panelOpen ? 0 : bottomInset,
                    ),
                    // Only the open panel keeps the inset, to pad its own
                    // content with; the timeline pads itself explicitly. The
                    // Builder reads the body's MediaQuery, whose top padding
                    // includes the app bar the timeline scrolls under.
                    child: Builder(
                      builder: (context) => MediaQuery.removePadding(
                        context: context,
                        removeBottom: !panelOpen,
                        child: Stack(
                          children: <Widget>[
                            if (accountConfig.wallpaperUrl != null)
                              // Its own layer, so scrolling the timeline on top
                              // does not paint the blurred wallpaper again.
                              RepaintBoundary(
                                child: ImageFiltered(
                                  imageFilter: ui.ImageFilter.blur(
                                    sigmaX: accountConfig.wallpaperBlur ?? 0.0,
                                    sigmaY: accountConfig.wallpaperBlur ?? 0.0,
                                  ),
                                  child: MxcImage(
                                    cacheKey: accountConfig.wallpaperUrl
                                        .toString(),
                                    uri: accountConfig.wallpaperUrl,
                                    fit: BoxFit.cover,
                                    height: MediaQuery.sizeOf(context).height,
                                    width: MediaQuery.sizeOf(context).width,
                                    isThumbnail: false,
                                    // Blurring is linear, so fading the image
                                    // before the blur looks the same as fading
                                    // the blurred result, without the offscreen
                                    // layer an Opacity widget needs.
                                    opacity:
                                        accountConfig.wallpaperOpacity ?? 0.5,
                                    placeholder: (_) => Container(),
                                  ),
                                ),
                              ),
                            // Message effects play over the timeline.
                            ScreenEffectHost(
                              child: GestureDetector(
                                onTap: controller.clearSingleSelectedEvent,
                                child: ChatEventList(controller: controller),
                              ),
                            ),
                            Positioned(
                              bottom: 0,
                              left: 0,
                              right: 0,
                              // The timeline leaves room for the composer as tall
                              // as it is laid out, from its first layout on: a
                              // draft put back when the chat opens can make it
                              // several lines tall before anything changes.
                              child: _ReportSize(
                                onSize: (size) =>
                                    controller.inputBarHeight.value =
                                        size.height,
                                child: Container(
                                  key: controller.inputBarKey,
                                  decoration: BoxDecoration(
                                    gradient: LinearGradient(
                                      colors: [
                                        theme.colorScheme.surface.withAlpha(0),
                                        theme.colorScheme.surface,
                                        theme.colorScheme.surface,
                                      ],
                                      begin: Alignment.topCenter,
                                      end: Alignment.bottomCenter,
                                    ),
                                  ),
                                  alignment: Alignment.center,
                                  child: AnimatedContainer(
                                    duration: FluffyThemes.animationDuration,
                                    curve: FluffyThemes.animationCurve,
                                    margin: EdgeInsets.all(
                                      bottomSheetPadding,
                                    ).copyWith(bottom: panelOpen ? 0 : null),
                                    child: controller.room.isExtinct
                                        ? ElevatedButton.icon(
                                            icon: const Icon(
                                              Icons.chevron_right,
                                            ),
                                            label: Text(
                                              L10n.of(context).enterNewChat,
                                            ),
                                            onPressed:
                                                controller.goToNewRoomAction,
                                          )
                                        : !controller
                                                  .room
                                                  .canSendDefaultMessages &&
                                              controller.room.membership !=
                                                  Membership.invite
                                        ? const SizedBox.shrink()
                                        : Material(
                                            clipBehavior: Clip.hardEdge,
                                            // The composer draws its own pill
                                            // beside the send button.
                                            color:
                                                controller.room.membership ==
                                                    .invite
                                                ? theme
                                                      .colorScheme
                                                      .surfaceContainer
                                                : Colors.transparent,
                                            // Square at the bottom while the
                                            // attachment panel meets the
                                            // screen's edge.
                                            borderRadius: BorderRadius.vertical(
                                              top: const Radius.circular(32),
                                              bottom: Radius.circular(
                                                panelOpen ? 0 : 32,
                                              ),
                                            ),
                                            child:
                                                controller.room.membership ==
                                                    .invite
                                                ? Row(
                                                    children: [
                                                      Expanded(
                                                        child: TextButton.icon(
                                                          style: TextButton.styleFrom(
                                                            padding:
                                                                const EdgeInsets.all(
                                                                  16,
                                                                ),
                                                            foregroundColor:
                                                                theme
                                                                    .colorScheme
                                                                    .error,
                                                          ),
                                                          icon: const Icon(
                                                            Icons
                                                                .cancel_outlined,
                                                          ),
                                                          onPressed: controller
                                                              .leaveChat,
                                                          label: Text(
                                                            L10n.of(
                                                              context,
                                                            ).decline,
                                                          ),
                                                        ),
                                                      ),
                                                      Expanded(
                                                        child: TextButton.icon(
                                                          style: TextButton.styleFrom(
                                                            padding:
                                                                const EdgeInsets.all(
                                                                  16,
                                                                ),
                                                          ),
                                                          icon: const Icon(
                                                            Icons
                                                                .check_outlined,
                                                          ),
                                                          onPressed: controller
                                                              .joinChat,
                                                          label: Text(
                                                            L10n.of(
                                                              context,
                                                            ).accept,
                                                          ),
                                                        ),
                                                      ),
                                                    ],
                                                  )
                                                : controller
                                                          .room
                                                          .isAbandonedDMRoom ==
                                                      true
                                                ? Row(
                                                    children: [
                                                      Expanded(
                                                        child: TextButton.icon(
                                                          style: TextButton.styleFrom(
                                                            padding:
                                                                const EdgeInsets.all(
                                                                  16,
                                                                ),
                                                            foregroundColor:
                                                                theme
                                                                    .colorScheme
                                                                    .error,
                                                          ),
                                                          icon: const Icon(
                                                            Icons
                                                                .archive_outlined,
                                                          ),
                                                          onPressed: controller
                                                              .leaveChat,
                                                          label: Text(
                                                            L10n.of(
                                                              context,
                                                            ).leave,
                                                          ),
                                                        ),
                                                      ),
                                                      Expanded(
                                                        child: TextButton.icon(
                                                          style: TextButton.styleFrom(
                                                            padding:
                                                                const EdgeInsets.all(
                                                                  16,
                                                                ),
                                                          ),
                                                          icon: const Icon(
                                                            Icons
                                                                .forum_outlined,
                                                          ),
                                                          onPressed: controller
                                                              .recreateChat,
                                                          label: Text(
                                                            L10n.of(
                                                              context,
                                                            ).reopenChat,
                                                          ),
                                                        ),
                                                      ),
                                                    ],
                                                  )
                                                : Column(
                                                    mainAxisSize: .min,
                                                    children: [
                                                      TermsComposerGate(
                                                        client: controller
                                                            .room
                                                            .client,
                                                        child: ChatComposer(
                                                          controller,
                                                        ),
                                                      ),
                                                      ChatEmojiPicker(
                                                        controller,
                                                      ),
                                                      AttachmentPanel(
                                                        controller,
                                                      ),
                                                    ],
                                                  ),
                                          ),
                                  ),
                                ),
                              ),
                            ),
                            if (controller.dragging)
                              Container(
                                color: theme.scaffoldBackgroundColor.withAlpha(
                                  230,
                                ),
                                alignment: Alignment.center,
                                child: const Icon(
                                  Icons.upload_outlined,
                                  size: 100,
                                ),
                              ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            );
            final page = _groupOnlineStatus(chat);
            if (sheet == null) return page;
            return Column(
              children: [
                sheet.header(context, ChatNetworkButton(controller)),
                Expanded(child: page),
              ],
            );
          },
        ),
      ),
    );
  }
}

/// Calls [onSize] with [child]'s size after each frame that laid it out at
/// a size it had not reported yet, the first layout included, which
/// [SizeChangedLayoutNotifier] leaves out.
class _ReportSize extends SingleChildRenderObjectWidget {
  final ValueChanged<Size> onSize;

  const _ReportSize({required this.onSize, required Widget super.child});

  @override
  RenderObject createRenderObject(BuildContext context) =>
      _RenderReportSize(onSize);

  @override
  void updateRenderObject(
    BuildContext context,
    _RenderReportSize renderObject,
  ) {
    renderObject.onSize = onSize;
  }
}

class _RenderReportSize extends RenderProxyBox {
  _RenderReportSize(this.onSize);

  ValueChanged<Size> onSize;
  Size? _reported;

  @override
  void performLayout() {
    super.performLayout();
    if (size == _reported) return;
    final laidOut = _reported = size;
    // Listeners rebuild, which they may not do during layout.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (attached && laidOut == _reported) onSize(laidOut);
    });
  }
}
