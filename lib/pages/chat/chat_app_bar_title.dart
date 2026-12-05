// SPDX-FileCopyrightText: 2019-Present Christian Kußowski
// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:fluffychat/config/themes.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pages/chat/add_merged_chat.dart';
import 'package:fluffychat/pages/chat/chat.dart';
import 'package:fluffychat/pages/chat/merged_network_menu.dart';
import 'package:fluffychat/pages/chat/send_from_menu.dart';
import 'package:fluffychat/utils/date_time_extension.dart';
import 'package:fluffychat/utils/haptics.dart';
import 'package:fluffychat/utils/matrix_features.dart';
import 'package:fluffychat/utils/matrix_sdk_extensions/matrix_locals.dart';
import 'package:fluffychat/utils/merged_contacts/merged_contact.dart';
import 'package:fluffychat/utils/merged_contacts/networks.dart';
import 'package:fluffychat/utils/merged_contacts/person_photo.dart';
import 'package:fluffychat/utils/merged_contacts/store.dart';
import 'package:fluffychat/utils/online_status.dart';
import 'package:fluffychat/utils/room_kind.dart';
import 'package:fluffychat/utils/send_warning/handles.dart';
import 'package:fluffychat/utils/send_warning/imessage_handles_contract.dart';
import 'package:fluffychat/utils/send_warning/send_warnings.dart';
import 'package:fluffychat/utils/shown_sync_status.dart';
import 'package:fluffychat/utils/sync_status_localization.dart';
import 'package:fluffychat/utils/verified_room_extension.dart';
import 'package:fluffychat/widgets/avatar.dart';
import 'package:fluffychat/widgets/group_avatar.dart';
import 'package:fluffychat/widgets/group_online_status_scope.dart';
import 'package:fluffychat/widgets/online_status_text.dart';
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
    // The network button shows the room being answered while replying, so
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
          statusLine: OnlineStatus.shortLineFor(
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
    required OnlineStatusShortLine? statusLine,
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
                  const GroupOnlineLine()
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
  final OnlineStatusShortLine? line;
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
        child: line == null ? null : OnlineStatusText(line, style: style),
      ),
    );
  }
}

/// How many people in a group are online, as its header shows it.
TextStyle _onlineCountStyle(BuildContext context) => TextStyle(
  fontSize: 12,
  fontWeight: FontWeight.w500,
  color: Theme.of(context).colorScheme.onSurface,
);

/// Under the title of a conversation of linked groups: how many of their
/// people are online, and nothing when nobody is. The chat's
/// [GroupOnlineStatusScope] knows.
class GroupOnlineLine extends StatelessWidget {
  const GroupOnlineLine({super.key});

  @override
  Widget build(BuildContext context) {
    final online = GroupOnlineStatusScope.onlineCountOf(context);
    return OnlineStatusLine(
      online == 0
          ? null
          : (start: '', game: L10n.of(context).countOnline(online), end: ''),
      style: _onlineCountStyle(context),
    );
  }
}

/// Under a group's title: how many of its people are online, if any are,
/// then who is in it, the user first and the others by name, as "2 online ·
/// You, Drew Andersen, Harrison Young", cut off with an ellipsis. The members
/// and the count come from the chat's [GroupOnlineStatusScope].
class GroupMembersLine extends StatelessWidget {
  final Room room;

  const GroupMembersLine({required this.room, super.key});

  @override
  Widget build(BuildContext context) {
    final l10n = L10n.of(context);
    final members = GroupOnlineStatusScope.membersOf(context, room);
    final online = GroupOnlineStatusScope.onlineCountOf(context);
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
            photo: addressBookPhotoOfRoom(room),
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

/// The network the chat's next message goes out on, in the app bar before
/// the menu: an extra-small tonal button (32 high, fully round) with the
/// network's logo (20) and a chevron (18), 10 from its start and 8 from its
/// end. A tap opens the menu of the chat's
/// networks (see [showMergedNetworkMenu]), each with who it reaches there;
/// when the selected one is an iMessage direct chat, a From item nested
/// under it with the user's address its messages go out from, which opens
/// a submenu to switch it (see [SendFromMenuEntry]); then "Add network",
/// which joins another chat to this one (see [openAddMergedChat]). While the menu is open the button takes the
/// selected fill and the chevron turns over.
///
/// Picking a network makes it the one the next message goes out on and the
/// contact's default, chosen on purpose for the send warnings
/// ([ChatController.switchNetwork]). With exactly two networks a long press flips straight
/// to the other one, with a selection tick, and the tooltip and the
/// long-press hint name it; with one, or three or more, a long press opens
/// the menu. While replying, editing or in a thread the network is fixed by
/// the message being answered: the menu shows the others faded and says
/// why, and a long press only opens it. In the share sheet the button sits
/// in the sheet's header ([ChatInSheet]).
class ChatNetworkButton extends StatefulWidget {
  final ChatController controller;

  const ChatNetworkButton(this.controller, {super.key});

  static const height = 32.0;

  @override
  State<ChatNetworkButton> createState() => _ChatNetworkButtonState();
}

class _ChatNetworkButtonState extends State<ChatNetworkButton> {
  bool _open = false;

  /// The From item's address, kept while the menu closes and opens again.
  SendFromController? _sendFrom;

  @override
  void dispose() {
    _sendFrom?.dispose();
    super.dispose();
  }

  ChatController get _controller => widget.controller;

  bool get _merged => _controller.mergedContact != null && _controller.isMerged;

  bool get _locked => _merged && _controller.composerTarget.locked;

  String get _selectedId =>
      _merged ? _controller.composerTarget.roomId : _controller.room.id;

  /// The chat's networks: a merged contact's, one per bridge space, else
  /// the one space the chat belongs to.
  List<MergedNetwork> _networks(MatrixLocals locals) {
    if (!_merged) {
      final room = _controller.room;
      final space = spacesByChild(room.client)[room.id];
      return [
        if (space != null)
          MergedNetwork(room, space, networkName(room, space, locals)),
      ];
    }
    // Same-people groups on one bridge are one network: one entry, for the
    // room the next message goes to.
    final target = _controller.composerTarget.roomId;
    final bySpace = <String, MergedNetwork>{};
    for (final network
        in _controller.mergedNetworks(locals) ?? const <MergedNetwork>[]) {
      final space = network.space;
      if (space == null) continue;
      if (!bySpace.containsKey(space.id) || network.room.id == target) {
        bySpace[space.id] = network;
      }
    }
    return bySpace.values.toList();
  }

  /// The network a long press flips to: the other of exactly two, while the
  /// network is not fixed by a message.
  MergedNetwork? _flipTarget(List<MergedNetwork> networks) =>
      _merged && !_locked && networks.length == 2
      ? networks.firstWhere((network) => network.room.id != _selectedId)
      : null;

  void _pick(String roomId) => _controller.switchNetwork(roomId);

  /// The chat the next message goes to, when it is an iMessage direct chat
  /// and so has an address to send from.
  Room? get _sendFromRoom {
    final room = _merged ? _controller.composerRoom : _controller.room;
    return isIMessageDirectChat(room) ? room : null;
  }

  /// The other person's name, as the From item's tooltip and submenu say
  /// it.
  String _personName(MatrixLocals locals) =>
      _controller.mergedContact?.displayName(locals) ??
      _controller.room.getLocalizedDisplayname(locals);

  /// The From item's controller for the chat the next message goes to, a
  /// new one when that chat changed, loaded afresh.
  SendFromController? _sendFromController(MatrixLocals locals) {
    final room = _sendFromRoom;
    if (_sendFrom?.room.id != room?.id) {
      _sendFrom?.dispose();
      _sendFrom = room == null
          ? null
          : SendFromController(
              room: room,
              name: _personName(locals),
              source: BridgeHandleSource.forClient(room.client),
              onFailure: _sendFromFailed,
            );
    }
    return _sendFrom?..load();
  }

  void _sendFromFailed(SendFromException failure) {
    if (!mounted) return;
    final l10n = L10n.of(context);
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          l10n.sendFromChangeFailed(sendFromFailureReason(l10n, failure)),
        ),
      ),
    );
  }

  Future<void> _openMenu(List<MergedNetwork> networks) async {
    final sendFrom = _sendFromController(MatrixLocals(L10n.of(context)));
    setState(() => _open = true);
    final picked = await showMergedNetworkMenu(
      context,
      networks: networks,
      selectedRoomId: _selectedId,
      defaultRoomId: _merged ? _controller.mergedDefaultRoomId : null,
      locked: _locked,
      offerAddNetwork: true,
      sendFrom: sendFrom == null ? null : SendFromMenuEntry(sendFrom),
    );
    if (!mounted) return;
    setState(() => _open = false);
    if (picked == addNetworkChoice) {
      await openAddMergedChat(context, _controller);
      return;
    }
    if (picked == sendFromChoice && sendFrom != null) {
      await _openSendFromPage(networks, sendFrom);
      return;
    }
    if (picked == null || picked == _selectedId || !_merged) return;
    _pick(picked);
  }

  /// The From item's submenu in the network menu's place, in a window too
  /// narrow to cascade: a pick starts the switch and, like the back row,
  /// opens the network menu again, the From item showing the switch.
  Future<void> _openSendFromPage(
    List<MergedNetwork> networks,
    SendFromController sendFrom,
  ) async {
    final state = sendFrom.state;
    if (state == null) return;
    setState(() => _open = true);
    final pick = await showSendFromSubmenu(
      context,
      state: state,
      name: sendFrom.name,
    );
    if (!mounted) return;
    setState(() => _open = false);
    if (pick == null) return;
    if (pick != sendFromBack) sendFrom.choose(pick);
    await _openMenu(networks);
  }

  /// A flip is felt as the selection tick alone; a long press that opens
  /// the menu as the platform's usual long press.
  void _longPress(List<MergedNetwork> networks) {
    final other = _flipTarget(networks);
    if (other == null) {
      Feedback.forLongPress(context);
      _openMenu(networks);
      return;
    }
    Haptics.instance.selectionFlipped();
    _pick(other.room.id);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = L10n.of(context);
    final theme = Theme.of(context);
    final networks = _networks(MatrixLocals(l10n));
    if (networks.isEmpty) return const SizedBox.shrink();
    final current = networks.firstWhere(
      (network) => network.room.id == _selectedId,
      orElse: () => networks.first,
    );
    final flip = _flipTarget(networks);
    return Semantics(
      key: const ValueKey('network-menu-button'),
      container: true,
      button: true,
      onLongPressHint: flip == null ? null : l10n.switchToNetwork(flip.name),
      child: Tooltip(
        // A long press is the button's own; the tooltip shows on hover.
        triggerMode: TooltipTriggerMode.manual,
        message: flip == null
            ? current.name
            : '${current.name}\n${l10n.holdToSwitchNetwork(flip.name)}',
        child: Material(
          color: _open
              ? theme.colorScheme.secondaryContainer
              : theme.colorScheme.surfaceContainerHigh,
          shape: const StadiumBorder(),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            // Feedback is given per gesture (see _longPress).
            enableFeedback: false,
            onTap: () {
              Feedback.forTap(context);
              _openMenu(networks);
            },
            onLongPress: () => _longPress(networks),
            child: SizedBox(
              height: ChatNetworkButton.height,
              child: Padding(
                padding: const EdgeInsetsDirectional.only(start: 10, end: 8),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  spacing: 2,
                  children: [
                    current.icon(size: 20),
                    AnimatedRotation(
                      turns: _open ? 0.5 : 0,
                      duration: FluffyThemes.animationDuration,
                      curve: FluffyThemes.animationCurve,
                      child: Icon(
                        Icons.expand_more,
                        size: 18,
                        color: _open
                            ? theme.colorScheme.onSecondaryContainer
                            : theme.colorScheme.onSurfaceVariant,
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
  }
}
