// SPDX-FileCopyrightText: 2019-Present Christian Kußowski
// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:fluffychat/config/themes.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pages/chat/add_merged_chat.dart';
import 'package:fluffychat/pages/chat/chat.dart';
import 'package:fluffychat/pages/chat/merged_network_menu.dart';
import 'package:fluffychat/pages/chat/network_switcher_chips.dart';
import 'package:fluffychat/utils/date_time_extension.dart';
import 'package:fluffychat/utils/matrix_features.dart';
import 'package:fluffychat/utils/matrix_sdk_extensions/matrix_locals.dart';
import 'package:fluffychat/utils/merged_contacts/merged_contact.dart';
import 'package:fluffychat/utils/merged_contacts/networks.dart';
import 'package:fluffychat/utils/merged_contacts/store.dart';
import 'package:fluffychat/utils/online_status.dart';
import 'package:fluffychat/utils/room_kind.dart';
import 'package:fluffychat/utils/shown_sync_status.dart';
import 'package:fluffychat/utils/sync_status_localization.dart';
import 'package:fluffychat/utils/verified_room_extension.dart';
import 'package:fluffychat/widgets/avatar.dart';
import 'package:fluffychat/widgets/group_avatar.dart';
import 'package:fluffychat/widgets/group_online_status.dart';
import 'package:fluffychat/widgets/presence_builder.dart';
import 'package:fluffychat/widgets/presence_dot.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:matrix/matrix.dart';

class ChatAppBarTitle extends StatelessWidget {
  final ChatController controller;
  const ChatAppBarTitle(this.controller, {super.key});

  @override
  Widget build(BuildContext context) => ValueListenableBuilder(
    // Merging or unmerging this chat changes its title.
    valueListenable: MergedContactsStore.forClient(
      controller.room.client,
    ).revision,
    builder: (context, _, _) => _build(context),
  );

  Widget _build(BuildContext context) {
    final room = controller.room;
    final contact = controller.mergedContact;
    final title =
        contact?.displayName(MatrixLocals(L10n.of(context))) ??
        room.chatDisplayname(MatrixLocals(L10n.of(context)));
    // The networks this chat reaches: each of a merged contact's, or the one
    // space a single chat belongs to.
    final networkSpaces = contact != null && controller.isMerged
        ? [
            for (final network
                in controller.mergedNetworks(MatrixLocals(L10n.of(context))) ??
                    const <MergedNetwork>[])
              network.space,
          ]
        : [spacesByChild(room.client)[room.id]];
    if (controller.selectedEvents.isNotEmpty) {
      return Text(
        controller.selectedEvents.length.toString(),
        style: TextStyle(
          color: Theme.of(context).colorScheme.onTertiaryContainer,
        ),
      );
    }
    // The network buttons show the room being answered while replying, so
    // the status follows the composer rather than [room].
    final sources = OnlineStatus.sourcesFor(
      contact != null && controller.isMerged ? controller.composerRoom : room,
      contact,
    );
    return PresencesBuilder(
      client: room.client,
      userIds: {for (final source in sources) source.userId},
      builder: (context, presences) {
        final shown = OnlineStatus.pick(sources, presences);
        final from = shown?.source;
        return _title(
          context,
          title: title,
          contact: contact,
          networkSpaces: networkSpaces,
          statusColor: OnlineStatus.colorOf(shown?.presence),
          statusLine: OnlineStatus.headerLineFor(
            L10n.of(context),
            shown?.presence,
            network: from != null && from.elsewhere
                ? networkName(
                    from.room,
                    spacesByChild(room.client)[from.room.id],
                    MatrixLocals(L10n.of(context)),
                  )
                : null,
          ),
        );
      },
    );
  }

  Widget _title(
    BuildContext context, {
    required String title,
    required MergedContact? contact,
    required List<Room?> networkSpaces,
    required Color? statusColor,
    required OnlineStatusHeaderLine? statusLine,
  }) {
    final room = controller.room;
    return InkWell(
      hoverColor: Colors.transparent,
      splashColor: Colors.transparent,
      highlightColor: Colors.transparent,
      onTap: controller.room.membership != .join
          ? null
          : controller.openDetails,
      child: Row(
        children: [
          PresenceDot(
            color: statusColor,
            child: Hero(
              tag: 'content_banner',
              child: ChatHeaderAvatar(
                room: room,
                contact: contact,
                name: title,
              ),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              mainAxisSize: .min,
              crossAxisAlignment: .start,
              children: [
                Row(
                  spacing: 4,
                  children: [
                    if (room.allUsersVerified)
                      Icon(
                        Icons.verified,
                        color: Theme.of(context).colorScheme.primary,
                        size: 16,
                      ),
                    Expanded(
                      child: Text(
                        title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontSize: 16),
                      ),
                    ),
                  ],
                ),
                if (contact != null && controller.isMerged && contact.isGroup)
                  GroupOnlineLine(rooms: contact.rooms)
                else if (contact != null && controller.isMerged)
                  OnlineStatusLine(statusLine)
                else if (contact != null)
                  _MergedRoomSwitcher(room: room, contact: contact)
                else if (room.isGroupChat)
                  GroupMembersLine(room: room)
                else if (networkSpaces.isNotEmpty)
                  OnlineStatusLine(statusLine)
                else
                  // The status as the app shows it, without a failure
                  // from while the app was away (see ShownSyncStatus).
                  ListenableBuilder(
                    listenable: ShownSyncStatus.of(room.client),
                    builder: (context, _) {
                      final status = ShownSyncStatus.of(room.client).latest;
                      final hide =
                          FluffyThemes.isColumnMode(context) ||
                          (room.client.onSync.value != null &&
                              status.status != SyncStatus.error &&
                              room.client.prevBatch != null);
                      final style = TextStyle(fontSize: 11);
                      return AnimatedSize(
                        duration: FluffyThemes.animationDuration,
                        child: hide
                            ? room.isOneToOne
                                  ? PresenceBuilder(
                                      userId: room.oneToOnePartnerId,
                                      builder: (context, presence) {
                                        final statusMessage = presence
                                            ?.statusMsg
                                            ?.trim();

                                        final lastActiveTimestamp =
                                            presence?.lastActiveTimestamp;

                                        final texts = [
                                          if (presence?.currentlyActive == true)
                                            L10n.of(context).currentlyActive
                                          else if (lastActiveTimestamp != null)
                                            L10n.of(context).lastActiveAgo(
                                              lastActiveTimestamp
                                                  .localizedTimeShort(context),
                                            ),
                                          ?statusMessage,
                                        ];
                                        final text = texts.join(' ◦ ');
                                        if (text.isEmpty) {
                                          return const SizedBox.shrink();
                                        }

                                        return Text(text, style: style);
                                      },
                                    )
                                  : Row(
                                      children: [
                                        if (room.summary.mJoinedMemberCount !=
                                            null)
                                          Text(
                                            L10n.of(context).countParticipants(
                                              (room
                                                          .summary
                                                          .mJoinedMemberCount ??
                                                      1) +
                                                  (room
                                                          .summary
                                                          .mInvitedMemberCount ??
                                                      0),
                                            ),
                                            maxLines: 1,
                                            style: style,
                                          ),
                                        if (room.topic.isNotEmpty) ...[
                                          Text(' ◦ ', style: style),
                                          Expanded(
                                            child: Text(
                                              room.topic,
                                              style: style,
                                              maxLines: 1,
                                            ),
                                          ),
                                        ],
                                      ],
                                    )
                            : Row(
                                children: [
                                  SizedBox.square(
                                    dimension: 10,
                                    child: CircularProgressIndicator.adaptive(
                                      strokeWidth: 1,
                                      value: status.progress,
                                    ),
                                  ),
                                  const SizedBox(width: 4),
                                  Expanded(
                                    child: Text(
                                      status.calcLocalizedString(context),
                                      style: TextStyle(fontSize: 12),
                                    ),
                                  ),
                                ],
                              ),
                      );
                    },
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// Under a bridged one-to-one chat's title: its online status on one line.
/// Takes no room without a [line], and makes it as the status comes and goes.
class OnlineStatusLine extends StatelessWidget {
  final OnlineStatusHeaderLine? line;
  final TextStyle style;

  const OnlineStatusLine(
    this.line, {
    this.style = const TextStyle(fontSize: 11),
    super.key,
  });

  @override
  Widget build(BuildContext context) {
    final line = this.line;
    return AnimatedSize(
      duration: FluffyThemes.animationDuration,
      curve: FluffyThemes.animationCurve,
      alignment: Alignment.topLeft,
      // Full width, so only the height animates.
      child: SizedBox(
        width: double.infinity,
        child: line == null
            ? null
            : Semantics(
                label: line.start + line.game + line.end,
                excludeSemantics: true,
                child: LayoutBuilder(
                  builder: (context, constraints) =>
                      _width(context, line.start) + _width(context, line.end) >
                          constraints.maxWidth
                      ? _part(line.start + line.game + line.end)
                      : Row(
                          children: [
                            if (line.start.isNotEmpty) _part(line.start),
                            Flexible(child: _part(line.game)),
                            if (line.end.isNotEmpty) _part(line.end),
                          ],
                        ),
                ),
              ),
      ),
    );
  }

  /// How wide [text] is as [_part] draws it.
  double _width(BuildContext context, String text) {
    if (text.isEmpty) return 0;
    final painter = TextPainter(
      text: TextSpan(
        text: text,
        style: DefaultTextStyle.of(context).style
            .merge(style)
            .merge(
              MediaQuery.boldTextOf(context)
                  ? const TextStyle(fontWeight: FontWeight.bold)
                  : null,
            ),
      ),
      textDirection: Directionality.of(context),
      textScaler: MediaQuery.textScalerOf(context),
      maxLines: 1,
    )..layout();
    final width = painter.width;
    painter.dispose();
    return width;
  }

  Widget _part(String text) => Text(
    text,
    maxLines: 1,
    softWrap: false,
    overflow: TextOverflow.ellipsis,
    style: style,
  );
}

/// How many people in a group are online, as its header shows it.
TextStyle _onlineCountStyle(BuildContext context) => TextStyle(
  fontSize: 12,
  fontWeight: FontWeight.w500,
  color: Theme.of(context).colorScheme.onSurface,
);

/// Under the title of a conversation of linked groups: how many of their
/// people are online, and nothing when nobody is.
class GroupOnlineLine extends StatelessWidget {
  final List<Room> rooms;

  const GroupOnlineLine({required this.rooms, super.key});

  @override
  Widget build(BuildContext context) => GroupMembersBuilder(
    rooms: rooms,
    maxMembers: GroupAvatar.maxLoadedMembers,
    builder: (context, members) => GroupOnlineStatusBuilder(
      client: rooms.first.client,
      members: members,
      builder: (context, status) => OnlineStatusLine(
        status.onlineCount == 0
            ? null
            : (
                start: '',
                game: L10n.of(context).countOnline(status.onlineCount),
                end: '',
              ),
        style: _onlineCountStyle(context),
      ),
    ),
  );
}

/// Under a group's title: how many of its people are online, if any are,
/// then who is in it, the user first and the others by name, as "2 online ·
/// You, Drew Andersen, Harrison Young", cut off with an ellipsis. The full
/// member list is asked for once per room; until it arrives the members in
/// memory are shown.
class GroupMembersLine extends StatelessWidget {
  final Room room;

  const GroupMembersLine({required this.room, super.key});

  @override
  Widget build(BuildContext context) => GroupMembersBuilder(
    rooms: [room],
    builder: (context, members) => GroupOnlineStatusBuilder(
      client: room.client,
      members: members,
      builder: (context, status) =>
          _line(context, members[room] ?? const [], status.onlineCount),
    ),
  );

  Widget _line(BuildContext context, List<User> members, int online) {
    final l10n = L10n.of(context);
    final skip = {
      room.client.userID,
      MatrixFeatures.forClient(room.client).bridgeOf(room)?.bot,
    };
    final names = [
      for (final m in members)
        if (!skip.contains(m.id)) m.calcDisplayname(),
    ]..sort();
    return Text.rich(
      TextSpan(
        children: [
          if (online > 0) ...[
            TextSpan(
              text: l10n.countOnline(online),
              style: _onlineCountStyle(context),
            ),
            const TextSpan(text: ' · '),
          ],
          TextSpan(text: [l10n.you, ...names].join(', ')),
        ],
      ),
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: TextStyle(
        fontSize: 12,
        color: Theme.of(context).colorScheme.onSurfaceVariant,
      ),
    );
  }
}

/// The picture beside a chat's title: a group without one, merged or not,
/// shows its members, as in the chat list; anything else its avatar. A
/// merged chat shows the room messages go to.
class ChatHeaderAvatar extends StatelessWidget {
  final Room room;
  final MergedContact? contact;
  final String name;

  const ChatHeaderAvatar({
    required this.room,
    required this.contact,
    required this.name,
    super.key,
  });

  @override
  Widget build(BuildContext context) {
    final shown = contact?.sendViaRoom ?? room;
    return GroupAvatar.shows(shown)
        ? GroupAvatar(room: shown, name: name, size: 32)
        : Avatar(
            mxContent: contact?.avatar ?? room.chatAvatar,
            name: name,
            size: 32,
          );
  }
}

/// Under the title of a chat that belongs to a merged contact: the network
/// shown, which opens the contact's other networks and switches to the one
/// picked.
class _MergedRoomSwitcher extends StatelessWidget {
  final Room room;
  final MergedContact contact;

  const _MergedRoomSwitcher({required this.room, required this.contact});

  @override
  Widget build(BuildContext context) {
    final networks = MergedNetwork.of(contact, MatrixLocals(L10n.of(context)));
    final current = networks.firstWhere((n) => n.room.id == room.id);
    return Builder(
      builder: (context) => InkWell(
        borderRadius: BorderRadius.circular(8),
        onTap: () async {
          final picked = await showMergedNetworkMenu(
            context,
            networks: networks,
            selectedRoomId: room.id,
            defaultRoomId: contact.sendViaRoom.id,
          );
          if (picked == null || picked == room.id || !context.mounted) return;
          // This room is shown on its own, so the other one is too.
          context.go('/rooms/$picked?single=1');
        },
        child: Row(
          mainAxisSize: MainAxisSize.min,
          spacing: 4,
          children: [
            current.icon(size: 14),
            Flexible(
              child: Text(
                current.name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: 11),
              ),
            ),
            const Icon(Icons.arrow_drop_down, size: 16),
          ],
        ),
      ),
    );
  }
}

/// The chat's networks in the app bar, before the menu, as a Material
/// connected button group of toggle icon buttons: extra-small buttons (32
/// high, 20 icon) 2 apart, the group's outer corners fully round and its
/// inner corners 8. The selected button is the network the next message goes
/// out on and takes the brighter fill; tapping another one switches
/// to it. While replying, editing or in a thread the network is fixed by the
/// message being answered, so the buttons do not respond.
class ChatNetworkIcons extends StatelessWidget {
  final ChatController controller;

  const ChatNetworkIcons(this.controller, {super.key});

  @override
  Widget build(BuildContext context) {
    final room = controller.room;
    final locals = MatrixLocals(L10n.of(context));
    final merged = controller.mergedContact != null && controller.isMerged;
    // One button per bridge space, picking the room to send to.
    NetworkSwitcherOption option(Room space, String roomId) =>
        NetworkSwitcherOption(
          id: roomId,
          name: space.chatDisplayname(locals),
          avatar: space.avatar,
        );
    final entries = <NetworkSwitcherOption>[];
    if (merged) {
      // Same-people groups on one bridge are one network: one button, for
      // the room the next message goes to.
      final target = controller.composerTarget.roomId;
      final bySpace = <String, (Room, String)>{};
      for (final network
          in controller.mergedNetworks(locals) ?? const <MergedNetwork>[]) {
        final space = network.space;
        if (space == null) continue;
        if (!bySpace.containsKey(space.id) || network.room.id == target) {
          bySpace[space.id] = (space, network.room.id);
        }
      }
      for (final (space, roomId) in bySpace.values) {
        entries.add(option(space, roomId));
      }
    } else {
      final space = spacesByChild(room.client)[room.id];
      if (space != null) entries.add(option(space, room.id));
    }
    if (entries.isEmpty) return const SizedBox.shrink();
    final locked = merged && controller.composerTarget.locked;
    return NetworkSwitcherChips(
      networks: entries,
      selectedId: merged ? controller.composerTarget.roomId : room.id,
      onPick: merged && !locked
          ? (roomId) {
              controller.setMergedSendVia(roomId);
              controller.pickSendViaRoom(roomId);
            }
          : null,
      trailing: AddMergedChatButton(
        controller,
        width: NetworkSwitcherChips.width,
        height: NetworkSwitcherChips.height,
      ),
    );
  }
}
