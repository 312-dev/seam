// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pages/chat_list/chat_list_item.dart';
import 'package:fluffychat/pages/chat_list/chat_list_swipe.dart';
import 'package:fluffychat/pages/chat_list/chat_visibility_actions.dart';
import 'package:fluffychat/pages/chat_list/merged_contact_list.dart';
import 'package:fluffychat/pages/chat_list/room_updates_builder.dart';
import 'package:fluffychat/utils/chat_visibility.dart';
import 'package:fluffychat/utils/merged_contacts/merged_contact.dart';
import 'package:fluffychat/widgets/avatar.dart';
import 'package:fluffychat/widgets/layouts/max_width_body.dart';
import 'package:fluffychat/widgets/matrix.dart';
import 'package:fluffychat/widgets/menu_row.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:matrix/matrix.dart';

/// The row at the top of the chat list that opens the Archived page, while
/// any chat is archived: the archive icon where a chat's avatar goes, the
/// names of the archived chats under its title, and how many there are.
/// Shaped and spaced like a chat row (see [ChatListItem]).
class ArchivedChatsRow extends StatelessWidget {
  final List<String> names;

  const ArchivedChatsRow({required this.names, super.key});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      child: Material(
        type: MaterialType.transparency,
        borderRadius: BorderRadius.circular(16),
        clipBehavior: Clip.hardEdge,
        child: ListTile(
          key: const ValueKey('archived-chats-row'),
          minVerticalPadding: 9,
          minTileHeight: 0,
          contentPadding: const EdgeInsets.only(left: 8, right: 16),
          leading: SizedBox.square(
            dimension: Avatar.defaultSize,
            child: Icon(Icons.archive_outlined, color: scheme.onSurfaceVariant),
          ),
          title: Text(
            L10n.of(context).archived,
            style: TextStyle(color: scheme.onSurface),
          ),
          subtitle: Text(
            names.join(', '),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(color: scheme.onSurfaceVariant),
          ),
          trailing: Text(
            '${names.length}',
            style: theme.textTheme.labelLarge?.copyWith(
              color: scheme.onSurfaceVariant,
            ),
          ),
          onTap: () => context.go('/rooms/archived'),
        ),
      ),
    );
  }
}

/// The Archived page, at `/rooms/archived`: the chats taken out of the
/// chat list with Archive, which come back on their own with the next
/// message. A swipe either way, a long press or a right-click puts one back
/// now (Unarchive); a tap opens it, leaving it archived.
class ArchivedChats extends StatefulWidget {
  const ArchivedChats({super.key});

  @override
  State<ArchivedChats> createState() => _ArchivedChatsState();
}

class _ArchivedChatsState extends State<ArchivedChats> {
  /// Lists the chats again after one was put back here, ahead of the echo
  /// of its account data.
  void _changed() {
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final l10n = L10n.of(context);
    final theme = Theme.of(context);
    final client = Matrix.of(context).client;
    return Scaffold(
      appBar: AppBar(
        leading: const Center(child: BackButton()),
        title: Text(l10n.archived),
      ),
      body: MaxWidthBody(
        withScrolling: false,
        child: RoomUpdatesBuilder(
          client: client,
          builder: (context) {
            final list = MergedChatList.build(
              client,
              client.rooms,
              (room) =>
                  room.membership == Membership.join && room.isArchivedChat,
            );
            if (list.rooms.isEmpty) {
              return Center(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  spacing: 16,
                  children: [
                    Icon(
                      Icons.archive_outlined,
                      size: 80,
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                    Text(l10n.noArchivedChats),
                  ],
                ),
              );
            }
            return ListView(
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(24, 4, 24, 12),
                  child: Text(
                    l10n.archivedChatsCaption,
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                ),
                for (final room in list.rooms)
                  _ArchivedChat(
                    key: ValueKey(room.id),
                    room: room,
                    contact: list.contacts[room.id],
                    onChanged: _changed,
                  ),
              ],
            );
          },
        ),
      ),
    );
  }
}

class _ArchivedChat extends StatelessWidget {
  final Room room;
  final MergedContact? contact;

  /// Called once the chat is put back.
  final VoidCallback onChanged;

  const _ArchivedChat({
    required this.room,
    required this.onChanged,
    this.contact,
    super.key,
  });

  List<Room> get _rooms => contact?.rooms ?? [room];

  Future<void> _unarchive(BuildContext context) => unarchiveChats(
    ScaffoldMessenger.of(context),
    L10n.of(context),
    _rooms,
    onChanged: onChanged,
  );

  Future<void> _showMenu(BuildContext context, Offset position) async {
    final overlay =
        Overlay.of(context).context.findRenderObject()! as RenderBox;
    final unarchive = await showMenu<bool>(
      context: context,
      position: RelativeRect.fromRect(
        position & Size.zero,
        Offset.zero & overlay.size,
      ),
      items: [
        menuRow(
          value: true,
          icon: Icons.unarchive_outlined,
          label: L10n.of(context).unarchive,
        ),
      ],
    );
    if (unarchive == true && context.mounted) await _unarchive(context);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = L10n.of(context);
    final action = SwipeAction(
      ChatSwipeAction.archive,
      l10n.unarchive,
      Icons.unarchive_outlined,
      () => _unarchive(context),
    );
    return ChatListSwipe(
      right: action,
      left: action,
      child: ChatListItem(
        room,
        contact: contact,
        onTap: () => context.go('/rooms/${room.id}'),
        onLongPress: (context, [position]) {
          final box = context.findRenderObject() as RenderBox?;
          _showMenu(
            context,
            position ??
                (box == null
                    ? Offset.zero
                    : box.localToGlobal(box.size.center(Offset.zero))),
          );
        },
      ),
    );
  }
}
