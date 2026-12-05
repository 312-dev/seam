// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';

import 'package:fluffychat/config/themes.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pages/chat_list/chat_list.dart';
import 'package:fluffychat/pages/chat_list/chat_list_header.dart';
import 'package:fluffychat/pages/chat_list/chat_visibility_actions.dart';
import 'package:fluffychat/pages/chat_list/merged_contact_actions.dart';
import 'package:fluffychat/pages/chat_list/move_to_category_sheet.dart';
import 'package:fluffychat/pages/chat_list/push_rule_state_cache.dart';
import 'package:fluffychat/utils/chat_categories/category_settings.dart';
import 'package:fluffychat/utils/chat_visibility.dart';
import 'package:fluffychat/utils/matrix_sdk_extensions/matrix_locals.dart';
import 'package:fluffychat/utils/merged_contacts/merge_rules.dart';
import 'package:fluffychat/utils/merged_contacts/merged_contact.dart';
import 'package:fluffychat/utils/merged_contacts/networks.dart';
import 'package:fluffychat/utils/merged_contacts/store.dart';
import 'package:fluffychat/utils/quick_actions.dart';
import 'package:fluffychat/utils/room_kind.dart';
import 'package:fluffychat/utils/room_unread.dart';
import 'package:fluffychat/widgets/adaptive_dialogs/show_modal_action_popup.dart';
import 'package:fluffychat/widgets/adaptive_dialogs/show_text_input_dialog.dart';
import 'package:fluffychat/widgets/future_loading_dialog.dart';
import 'package:fluffychat/widgets/menu_row.dart';
import 'package:fluffychat/widgets/merged_contacts/manage_merged_contact_sheet.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:matrix/matrix.dart';

/// A chat picked in the chat list's selection mode: a room, or a merged
/// contact together with the room it is listed under.
class SelectedChat {
  final Room room;
  final MergedContact? contact;

  const SelectedChat(this.room, [this.contact]);

  /// The rooms an action on this chat applies to: every room of a contact.
  List<Room> get rooms => contact?.rooms ?? [room];

  bool get isJoined => rooms.every((room) => room.membership == .join);

  bool get isPinned => contact?.isFavourite ?? room.isFavourite;

  bool get isLowPriority => contact?.isLowPriority ?? room.isLowPriority;

  bool get isMuted =>
      contact?.isMuted ?? room.cachedPushRuleState != PushRuleState.notify;

  bool get isUnread => contact == null
      ? room.countsAsUnread
      : contact!.markedUnread || contact!.isUnread;
}

enum _MoreAction {
  openInNewWindow,
  mergeWith,
  manage,
  unmerge,
  mergeSelected,
  goToSpace,
  addToSpace,
  lowPriority,
  moveToCategory,
  addTag,
  removeTag,
  block,
  leave;

  IconData get icon => switch (this) {
    openInNewWindow => Icons.open_in_new,
    mergeWith || mergeSelected => Icons.call_merge,
    manage => Icons.manage_accounts_outlined,
    unmerge => Icons.call_split,
    goToSpace => Icons.workspaces_outlined,
    addToSpace => Icons.add_circle_outline,
    lowPriority => Icons.low_priority,
    moveToCategory => Icons.drive_file_move_outlined,
    addTag => Icons.label_outline,
    removeTag => Icons.label_off_outlined,
    block => Icons.block,
    leave => Icons.logout,
  };

  /// Drawn in the error colour in a menu.
  bool get destructive => this == block || this == leave;
}

/// The chat list's app bar while chats are selected on a phone or without
/// the app-drawn title bar: a close button, the number of chats, and the
/// actions for all of them (see [_selectionActions]). Under the title bar
/// the same controls float at the bottom instead (see
/// [ChatListSelectionToolbar]).
class ChatListSelectionBar extends StatelessWidget {
  final ChatListController controller;

  const ChatListSelectionBar({required this.controller, super.key});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final l10n = L10n.of(context);
    final chats = controller.selectedChats;
    return SliverAppBar(
      // The height of the search header it takes the place of.
      toolbarHeight: chatListHeaderHeight(context),
      pinned: true,
      scrolledUnderElevation: 0,
      backgroundColor: theme.colorScheme.surfaceContainer,
      automaticallyImplyLeading: false,
      leading: IconButton(
        tooltip: l10n.clearSelection,
        icon: const Icon(Icons.close_outlined),
        onPressed: controller.clearSelection,
      ),
      titleSpacing: 0,
      title: _SelectedCount(chats.length),
      actions: [
        ..._selectionActions(context, controller),
        const SizedBox(width: 4),
      ],
    );
  }
}

/// While chats are selected in the chat list under the app-drawn title bar:
/// the selection bar's close button, count and actions as a Material
/// floating toolbar at the bottom of the list, in New chat's place, so the
/// chats stay where they are. It is 64 high and fully rounded, in the
/// surface container color at elevation level 3, with 8 at each end and 4
/// between its buttons.
class ChatListSelectionToolbar extends StatelessWidget {
  final ChatListController controller;

  const ChatListSelectionToolbar({required this.controller, super.key});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final buttons = [
      IconButton(
        tooltip: L10n.of(context).clearSelection,
        icon: const Icon(Icons.close_outlined),
        onPressed: controller.clearSelection,
      ),
      Padding(
        padding: const EdgeInsets.symmetric(horizontal: 4),
        child: _SelectedCount(controller.selectedChats.length),
      ),
      ..._selectionActions(context, controller),
    ];
    return Material(
      color: theme.colorScheme.surfaceContainer,
      elevation: 6,
      shadowColor: theme.colorScheme.shadow,
      shape: const StadiumBorder(),
      child: SizedBox(
        height: 64,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 8),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              for (final (i, button) in buttons.indexed) ...[
                if (i > 0) const SizedBox(width: 4),
                button,
              ],
            ],
          ),
        ),
      ),
    );
  }
}

/// How many chats are selected, read out as "2 selected".
class _SelectedCount extends StatelessWidget {
  final int count;

  const _SelectedCount(this.count);

  @override
  Widget build(BuildContext context) => Semantics(
    label: L10n.of(context).countSelected(count),
    excludeSemantics: true,
    child: Text('$count', style: Theme.of(context).textTheme.titleLarge),
  );
}

/// The selection's actions, shared by the bar and the floating toolbar.
/// Pin, mute and read/unread each set every selected chat the same way:
/// pinned unless all already are, and so on. Whatever applies to only some
/// selections waits in the overflow menu, and an action that does not
/// apply is left out.
List<Widget> _selectionActions(
  BuildContext context,
  ChatListController controller,
) {
  final l10n = L10n.of(context);
  final chats = controller.selectedChats;
  final joined = chats.isNotEmpty && chats.every((chat) => chat.isJoined);
  final pin = !chats.every((chat) => chat.isPinned);
  final mute = !chats.every((chat) => chat.isMuted);
  final markRead = chats.any((chat) => chat.isUnread);
  final leavesInvites = chats.every((chat) => chat.room.membership == .invite);
  final more = _moreActions(controller, chats);
  return [
    // A low priority chat is never pinned, so pinning stays out of a
    // selection that has one, as Low priority does for pinned chats.
    if (joined && !chats.any((chat) => chat.isLowPriority))
      IconButton(
        tooltip: pin ? l10n.pin : l10n.unpin,
        icon: Icon(pin ? Icons.push_pin_outlined : Icons.push_pin),
        onPressed: () => setSelectedPinned(controller, chats, pin),
      ),
    if (joined)
      IconButton(
        tooltip: mute ? l10n.muteChat : l10n.unmuteChat,
        icon: Icon(
          mute
              ? Icons.notifications_off_outlined
              : Icons.notifications_outlined,
        ),
        onPressed: () => setSelectedMuted(controller, chats, mute),
      ),
    if (joined)
      IconButton(
        tooltip: markRead ? l10n.markAsRead : l10n.markAsUnread,
        icon: Icon(
          markRead
              ? Icons.mark_email_read_outlined
              : Icons.mark_email_unread_outlined,
        ),
        onPressed: () => setSelectedRead(controller, chats, markRead),
      ),
    // Joined chats are archived or deleted for the user here, and left from
    // the overflow menu; invites are declined.
    if (joined)
      IconButton(
        tooltip: l10n.archive,
        icon: const Icon(Icons.archive_outlined),
        onPressed: () => archiveSelected(controller, chats),
      ),
    if (joined)
      IconButton(
        tooltip: l10n.deleteChat,
        icon: const Icon(Icons.delete_outlined),
        onPressed: () => deleteSelected(controller, chats),
      )
    else if (leavesInvites)
      IconButton(
        tooltip: l10n.delete,
        icon: const Icon(Icons.delete_outlined),
        onPressed: () => leaveSelected(controller, chats),
      ),
    if (more.isNotEmpty)
      PopupMenuButton<_MoreAction>(
        tooltip: l10n.more,
        icon: const Icon(Icons.more_vert),
        onSelected: (action) => _onMore(controller, chats, action),
        itemBuilder: (context) => [
          for (final (action, label) in more)
            menuRow(
              value: action,
              icon: action.icon,
              label: label,
              destructive: action.destructive,
            ),
        ],
      ),
  ];
}

/// One entry of a single chat's menu: the right-click menu and the peek's
/// (see `showChatPeek`) list the same entries in the same order.
class ChatMenuEntry {
  final String label;
  final IconData icon;
  final Future<void> Function() onSelected;

  /// Drawn in the error colour: leaving the chat or declining its invite,
  /// or blocking whoever sent the invite.
  final bool destructive;

  const ChatMenuEntry(
    this.label,
    this.icon,
    this.onSelected, {
    this.destructive = false,
  });
}

/// The selection bar's actions for [room] alone, without selecting it:
/// opening it in a new window first, as in the bar's overflow menu, then
/// pin, mute, read and archive, the overflow entries, and last the ones
/// that remove it: delete for the user, then leave (or, for an invite,
/// decline).
List<ChatMenuEntry> chatMenuEntries(ChatListController controller, Room room) {
  final l10n = L10n.of(controller.context);
  final chats = [SelectedChat(room, controller.mergedContactFor(room))];
  final chat = chats.single;
  final more = _moreActions(controller, chats);
  ChatMenuEntry moreEntry(_MoreAction action, String label) => ChatMenuEntry(
    label,
    action.icon,
    () => _onMore(controller, chats, action),
    destructive: action.destructive,
  );
  const ends = {_MoreAction.openInNewWindow, _MoreAction.leave};
  return [
    for (final (action, label) in more)
      if (action == _MoreAction.openInNewWindow) moreEntry(action, label),
    if (chat.isJoined && !chat.isLowPriority)
      ChatMenuEntry(
        chat.isPinned ? l10n.unpin : l10n.pin,
        chat.isPinned ? Icons.push_pin : Icons.push_pin_outlined,
        () => setSelectedPinned(controller, chats, !chat.isPinned),
      ),
    if (chat.isJoined)
      ChatMenuEntry(
        chat.isMuted ? l10n.unmuteChat : l10n.muteChat,
        chat.isMuted
            ? Icons.notifications_outlined
            : Icons.notifications_off_outlined,
        () => setSelectedMuted(controller, chats, !chat.isMuted),
      ),
    if (chat.isJoined)
      ChatMenuEntry(
        chat.isUnread ? l10n.markAsRead : l10n.markAsUnread,
        chat.isUnread
            ? Icons.mark_email_read_outlined
            : Icons.mark_email_unread_outlined,
        () => setSelectedRead(controller, chats, chat.isUnread),
      ),
    if (chat.isJoined)
      ChatMenuEntry(
        l10n.archive,
        Icons.archive_outlined,
        () => archiveSelected(controller, chats),
      ),
    for (final (action, label) in more)
      if (!ends.contains(action)) moreEntry(action, label),
    if (chat.isJoined)
      ChatMenuEntry(
        l10n.deleteChat,
        Icons.delete_outlined,
        () => deleteSelected(controller, chats),
        destructive: true,
      ),
    for (final (action, label) in more)
      if (action == _MoreAction.leave) moreEntry(action, label),
    if (room.membership == .invite)
      ChatMenuEntry(
        l10n.delete,
        Icons.delete_outlined,
        () => leaveSelected(controller, chats),
        destructive: true,
      ),
  ];
}

/// The menu a right-click on [room]'s row opens at [position]: the
/// entries of [chatMenuEntries], each with its icon, and a divider above
/// the destructive ones at the end.
Future<void> showChatContextMenu(
  ChatListController controller,
  Room room,
  Offset position,
) async {
  final context = controller.context;
  final overlay = Overlay.of(context).context.findRenderObject()! as RenderBox;
  final entries = chatMenuEntries(controller, room);
  final firstDestructive = entries.indexWhere((entry) => entry.destructive);
  final choice = await showMenu<Future<void> Function()>(
    context: context,
    position: RelativeRect.fromRect(
      position & Size.zero,
      Offset.zero & overlay.size,
    ),
    items: [
      for (final (i, entry) in entries.indexed) ...[
        if (i == firstDestructive && i > 0) const PopupMenuDivider(),
        menuRow(
          value: entry.onSelected,
          icon: entry.icon,
          label: entry.label,
          destructive: entry.destructive,
        ),
      ],
    ],
  );
  await choice?.call();
}

/// The spaces the user may add a chat to that do not hold all of [rooms],
/// A space among [rooms] is not offered for itself.
@visibleForTesting
List<Room> spacesToAddTo(Client client, List<Room> rooms) => [
  for (final space in client.rooms)
    if (space.isSpace &&
        space.canChangeStateEvent(EventTypes.SpaceChild) &&
        rooms.any(
          (room) =>
              room.id != space.id &&
              !space.spaceChildren.any((c) => c.roomId == room.id),
        ))
      space,
];

/// The overflow menu entries for [chats], with their labels, in menu order.
List<(_MoreAction, String)> _moreActions(
  ChatListController controller,
  List<SelectedChat> chats,
) {
  if (chats.isEmpty) return const [];
  final l10n = L10n.of(controller.context);
  final client = chats.first.room.client;
  final joined = chats.every((chat) => chat.isJoined);
  final rooms = [for (final chat in chats) ...chat.rooms];
  final addToSpace = joined && spacesToAddTo(client, rooms).isNotEmpty;
  final lowPriority = joined && !chats.any((chat) => chat.isPinned);
  final lowPriorityLabel = chats.every((chat) => chat.isLowPriority)
      ? l10n.unsetLowPriority
      : l10n.setLowPriority;
  final single = chats.length == 1 ? chats.single : null;
  final room = single?.room;

  return [
    if (single != null && controller.chatWindowTarget(single.room) != null)
      (_MoreAction.openInNewWindow, l10n.openInNewWindow),
    if (single != null && single.contact != null) ...[
      (_MoreAction.manage, l10n.manageLinkedChats),
      (_MoreAction.unmerge, l10n.unmerge),
    ] else if (room != null) ...[
      if (joined && room.isOneToOne) (_MoreAction.mergeWith, l10n.mergeWith),
      if (spacesByChild(client)[room.id] case final space?)
        (
          _MoreAction.goToSpace,
          l10n.goToSpace(space.chatDisplayname(MatrixLocals(l10n))),
        ),
    ] else if (canMergeTogether(client, [for (final chat in chats) chat.rooms]))
      (_MoreAction.mergeSelected, l10n.mergeTheseChats),
    if (addToSpace) (_MoreAction.addToSpace, l10n.addToSpace),
    if (lowPriority) (_MoreAction.lowPriority, lowPriorityLabel),
    if (room != null &&
        single!.contact == null &&
        joined &&
        ChatCategorySettings.of(client).enabled)
      (_MoreAction.moveToCategory, l10n.moveChatToCategory),
    if (room != null && single!.contact == null && joined)
      controller.activeTag == null
          ? (_MoreAction.addTag, l10n.addTag)
          : (_MoreAction.removeTag, l10n.removeTag),
    if (room != null && single!.contact == null && room.membership == .invite)
      (_MoreAction.block, l10n.block),
    // Invites are declined with the bar's Delete instead.
    if (!chats.every((chat) => chat.room.membership == .invite))
      (_MoreAction.leave, l10n.leaveConversation),
  ];
}

/// Pins every selected chat when [pin], else unpins them, and ends the
/// selection. The chats move at once; the change is sent behind (see
/// [QuickActions]), and put back with a snack bar if it fails.
Future<void> setSelectedPinned(
  ChatListController controller,
  List<SelectedChat> chats,
  bool pin,
) async {
  final l10n = L10n.of(controller.context);
  final messenger = ScaffoldMessenger.of(controller.context);
  final changes = [
    for (final chat in chats)
      for (final room in chat.rooms)
        if (room.isFavourite != pin) room.setFavouriteQuickly(pin),
  ];
  controller.clearSelection();
  await reportQuickActions(
    messenger,
    pin ? l10n.couldntPin : l10n.couldntUnpin,
    changes,
  );
}

/// Mutes every selected chat when [mute] (mentions still notify), else
/// turns their notifications back on, and ends the selection; at once, as
/// [setSelectedPinned] does.
Future<void> setSelectedMuted(
  ChatListController controller,
  List<SelectedChat> chats,
  bool mute,
) async {
  final l10n = L10n.of(controller.context);
  final messenger = ScaffoldMessenger.of(controller.context);
  final changes = [
    for (final chat in chats)
      for (final room in chat.rooms)
        if ((room.cachedPushRuleState == PushRuleState.notify) == mute)
          room.setPushRuleStateQuickly(
            mute ? PushRuleState.mentionsOnly : PushRuleState.notify,
          ),
  ];
  controller.clearSelection();
  await reportQuickActions(
    messenger,
    mute ? l10n.couldntMute : l10n.couldntUnmute,
    changes,
  );
}

/// Marks every selected chat read when [read], else unread, and ends the
/// selection; at once, as [setSelectedPinned] does. A merged contact is
/// marked unread through its `send_via` room, as one marked room is enough
/// to light up the contact.
Future<void> setSelectedRead(
  ChatListController controller,
  List<SelectedChat> chats,
  bool read,
) async {
  final l10n = L10n.of(controller.context);
  final messenger = ScaffoldMessenger.of(controller.context);
  final changes = read
      ? [
          for (final chat in chats)
            for (final room in chat.rooms)
              if (room.isUnread) room.markReadQuickly(),
        ]
      : [
          for (final chat in chats)
            if (!chat.isUnread)
              (chat.contact?.sendViaRoom ?? chat.room).markUnreadQuickly(),
        ];
  controller.clearSelection();
  await reportQuickActions(
    messenger,
    read ? l10n.couldntMarkRead : l10n.couldntMarkUnread,
    changes,
  );
}

/// Makes every selected chat low priority when [lowPriority], else takes
/// them out of it, and ends the selection; at once, as [setSelectedPinned]
/// does. Returns the rooms it changes, without waiting for the server.
List<Room> setSelectedLowPriority(
  ChatListController controller,
  List<SelectedChat> chats,
  bool lowPriority,
) {
  final l10n = L10n.of(controller.context);
  final messenger = ScaffoldMessenger.of(controller.context);
  final rooms = [
    for (final chat in chats)
      for (final room in chat.rooms)
        if (room.isLowPriority != lowPriority) room,
  ];
  final changes = [
    for (final room in rooms) room.setLowPriorityQuickly(lowPriority),
  ];
  controller.clearSelection();
  unawaited(
    reportQuickActions(messenger, l10n.couldntChangeLowPriority, changes),
  );
  return rooms;
}

/// Asks, then leaves every room of the selected chats (declining the
/// invites among them) and ends the selection. The question says what
/// leaving does for the kind of chat (see [leaveChatsMessage]).
Future<void> leaveSelected(
  ChatListController controller,
  List<SelectedChat> chats,
) async {
  final rooms = [for (final chat in chats) ...chat.rooms];
  if (!await confirmLeaveChats(controller.context, rooms)) return;
  controller.clearSelection();
}

/// The name a chat list row shows for [chat].
String _nameOf(ChatListController controller, SelectedChat chat) {
  final locals = MatrixLocals(L10n.of(controller.context));
  return chat.contact?.displayName(locals) ?? chat.room.chatDisplayname(locals);
}

/// Archives every room of the selected chats (see
/// [ChatVisibility.archive]), offers to undo that, and ends the selection.
Future<void> archiveSelected(
  ChatListController controller,
  List<SelectedChat> chats,
) async {
  final rooms = [for (final chat in chats) ...chat.rooms];
  archiveChatsWithUndo(
    controller.context,
    rooms,
    name: chats.length == 1 ? _nameOf(controller, chats.single) : null,
    onChanged: controller.chatsChanged,
  );
  controller.clearSelection();
}

/// Asks, then deletes every room of the selected chats for the user only
/// (see [ChatVisibility.deleteForMe]), and ends the selection.
Future<void> deleteSelected(
  ChatListController controller,
  List<SelectedChat> chats,
) async {
  final rooms = [for (final chat in chats) ...chat.rooms];
  if (!await confirmDeleteChatsForMe(controller.context, rooms)) return;
  controller.chatsChanged();
  controller.clearSelection();
}

/// Merges the selected chats into one conversation: into the first merged
/// contact among them when there is one (see [mergeAnchor]), else into a
/// new one. Then ends the selection.
Future<void> mergeSelected(
  ChatListController controller,
  List<SelectedChat> chats,
) async {
  final client = chats.first.room.client;
  final groups = [for (final chat in chats) chat.rooms];
  final anchor = mergeAnchor(groups);
  final into = chats[groups.indexOf(anchor)].contact;
  final roomIds = [
    for (final room in anchor) room.id,
    for (final group in groups)
      if (!identical(group, anchor)) ...group.map((room) => room.id),
  ];
  await showFutureLoadingDialog(
    context: controller.context,
    future: () => MergedContactsStore.forClient(
      client,
    ).merge(roomIds, intoContactId: into?.id),
  );
  controller.clearSelection();
}

Future<void> _onMore(
  ChatListController controller,
  List<SelectedChat> chats,
  _MoreAction action,
) async {
  final context = controller.context;
  final l10n = L10n.of(context);
  final room = chats.first.room;
  final client = room.client;
  final rooms = [for (final chat in chats) ...chat.rooms];

  switch (action) {
    case _MoreAction.openInNewWindow:
      controller.openInNewWindow(room);
      controller.clearSelection();
    case _MoreAction.mergeWith:
      controller.clearSelection();
      await mergeChatWith(controller, room);
    case _MoreAction.manage:
      controller.clearSelection();
      await showManageMergedContactSheet(context, chats.single.contact!.id);
    case _MoreAction.unmerge:
      if (await confirmUnmerge(context, client, chats.single.contact!.id)) {
        controller.clearSelection();
      }
    case _MoreAction.mergeSelected:
      await mergeSelected(controller, chats);
    case _MoreAction.goToSpace:
      final space = spacesByChild(client)[room.id];
      controller.clearSelection();
      if (space != null) await controller.setActiveSpace(space.id);
    case _MoreAction.addToSpace:
      final spaces = spacesToAddTo(client, rooms);
      final space = await showModalActionPopup(
        context: context,
        title: l10n.space,
        cancelLabel: l10n.cancel,
        actions: [
          for (final space in spaces)
            AdaptiveModalAction(
              value: space,
              label: space.chatDisplayname(MatrixLocals(l10n)),
            ),
        ],
      );
      if (space == null || !context.mounted) return;
      await showFutureLoadingDialog(
        context: context,
        future: () async {
          for (final room in rooms) {
            if (room.id == space.id ||
                space.spaceChildren.any((c) => c.roomId == room.id)) {
              continue;
            }
            await space.setSpaceChild(room.id);
          }
        },
      );
      controller.clearSelection();
    case _MoreAction.lowPriority:
      setSelectedLowPriority(
        controller,
        chats,
        !chats.every((chat) => chat.isLowPriority),
      );
    case _MoreAction.moveToCategory:
      controller.clearSelection();
      await showMoveToCategorySheet(controller, room);
    case _MoreAction.addTag:
      final existingTags = List.of(controller.roomTags.keys);
      existingTags.removeWhere(room.tags.containsKey);
      String? tag;
      if (existingTags.isNotEmpty) {
        tag = await showModalActionPopup<String?>(
          context: context,
          actions: [
            ...existingTags.map((tag) {
              final displayTag = tag.replaceFirst('u.', '');
              return AdaptiveModalAction(label: displayTag, value: displayTag);
            }),
            AdaptiveModalAction(label: l10n.createNewTag, value: null),
          ],
        );
        if (!context.mounted) return;
      }
      tag ??= await showTextInputDialog(
        context: context,
        title: l10n.addTag,
        hintText: l10n.tagName,
      );
      final newTag = tag;
      if (!context.mounted || newTag == null) return;
      await showFutureLoadingDialog(
        context: context,
        future: () => room.addTag('u.$newTag'),
      );
      controller.clearSelection();
    case _MoreAction.removeTag:
      await showFutureLoadingDialog(
        context: context,
        future: () => room.removeTag(controller.activeTag!),
      );
      controller.clearSelection();
    case _MoreAction.block:
      final inviteEvent = await room.requestUser(client.userID!);
      if (!context.mounted) return;
      controller.clearSelection();
      context.go(
        '/rooms/settings/security/ignorelist',
        extra: inviteEvent?.senderId,
      );
    case _MoreAction.leave:
      await leaveSelected(controller, chats);
  }
}

/// Stands in for a selected chat's avatar: a check in a filled circle.
class SelectedChatMark extends StatelessWidget {
  final double size;

  const SelectedChatMark({required this.size, super.key});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: theme.colorScheme.primaryContainer,
        shape: BoxShape.circle,
      ),
      child: Icon(
        Icons.check,
        size: size * 0.5,
        color: theme.colorScheme.onPrimaryContainer,
      ),
    );
  }
}

/// Swaps [child], a chat's avatar, for a [SelectedChatMark] of [size] while
/// [selected], with a quick flip-like scale.
class SelectableAvatar extends StatelessWidget {
  final bool selected;
  final double size;
  final Widget child;

  const SelectableAvatar({
    required this.selected,
    required this.size,
    required this.child,
    super.key,
  });

  @override
  Widget build(BuildContext context) => AnimatedSwitcher(
    duration: FluffyThemes.animationDuration,
    switchInCurve: FluffyThemes.animationCurve,
    switchOutCurve: FluffyThemes.animationCurve,
    transitionBuilder: (child, animation) =>
        ScaleTransition(scale: animation, child: child),
    child: selected
        ? SelectedChatMark(key: const ValueKey(true), size: size)
        : KeyedSubtree(key: const ValueKey(false), child: child),
  );
}
