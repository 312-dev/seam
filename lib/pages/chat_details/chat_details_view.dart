// SPDX-FileCopyrightText: 2019-Present Christian Kußowski
// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:math';

import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pages/chat_details/chat_details.dart';
import 'package:fluffychat/pages/chat_details/participant_list_item.dart';
import 'package:fluffychat/pages/media_browser/chat_media_card.dart';
import 'package:fluffychat/pages/settings/settings.dart';
import 'package:fluffychat/utils/matrix_features.dart';
import 'package:fluffychat/utils/matrix_sdk_extensions/matrix_locals.dart';
import 'package:fluffychat/utils/merged_contacts/network_identity.dart';
import 'package:fluffychat/utils/merged_contacts/networks.dart';
import 'package:fluffychat/utils/merged_contacts/person_photo.dart';
import 'package:fluffychat/utils/new_chat/add_people.dart';
import 'package:fluffychat/utils/platform_infos.dart';
import 'package:fluffychat/utils/room_features.dart';
import 'package:fluffychat/utils/room_kind.dart';
import 'package:fluffychat/utils/verified_room_extension.dart';
import 'package:fluffychat/widgets/avatar.dart';
import 'package:fluffychat/widgets/chat_settings_popup_menu.dart';
import 'package:fluffychat/widgets/future_loading_dialog.dart';
import 'package:fluffychat/widgets/group_avatar.dart';
import 'package:fluffychat/widgets/group_online_status.dart';
import 'package:fluffychat/widgets/matrix.dart';
import 'package:fluffychat/widgets/menu_row.dart';
import 'package:flutter_linkify/flutter_linkify.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:matrix/matrix.dart';

import '../../utils/url_launcher.dart';
import '../../widgets/mxc_image_viewer.dart';
import '../../widgets/qr_code_viewer.dart';

/// A chat's details in the Material 3 layout of a messaging app's
/// conversation details: a large avatar and name, a row of tonal action
/// buttons, the media card, and grouped rounded cards for the network,
/// the description, the settings, leaving, encryption and the people.
/// Once the avatar scrolls away the app bar shows a small copy of it.
class ChatDetailsView extends StatelessWidget {
  final ChatDetailsController controller;

  const ChatDetailsView(this.controller, {super.key});

  /// The widest the cards get, centred on wider screens.
  static const maxContentWidth = 640.0;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final l10n = L10n.of(context);

    final room = Matrix.of(context).client.getRoomById(controller.roomId!);
    if (room == null) {
      return Scaffold(
        appBar: AppBar(title: Text(l10n.oopsSomethingWentWrong)),
        body: Center(child: Text(l10n.youAreNoLongerParticipatingInThisChat)),
      );
    }

    final directChatMatrixID = room.directChatMatrixID;
    final features = MatrixFeatures.forClient(room.client);
    // A chat bridged to another network shows the person, not the Matrix
    // plumbing: no room address, permissions or member list for a direct
    // chat, and name and photo only where the network takes them.
    final plumbing = features.isRelevant(
      MatrixFeature.roomPlumbing,
      room: room,
    );
    final bridgedDirectChat = !plumbing && room.isOneToOne;
    bool canChange(String type) =>
        room.canChangeStateEvent(type) &&
        (plumbing || RoomFeatures.of(room).allowsState(type));
    // A group lists its people, each with their network and number. Its
    // bridge bot is plumbing and is left out of both the list and the
    // count.
    final isGroup = room.isGroupChat;
    final ownId = room.client.userID;
    final networkSpace = spacesByChild(room.client)[room.id];
    final networkLabel =
        features.bridgeOf(room)?.network ??
        networkSpace?.chatDisplayname(MatrixLocals(l10n));
    final hiddenBot = isGroup && !plumbing
        ? features.bridgeOf(room)?.bot
        : null;

    return StreamBuilder(
      stream: controller.roomStateUpdates(room),
      builder: (context, snapshot) {
        var members = room.getParticipants().toList()
          ..sort((b, a) => a.powerLevel.level.compareTo(b.powerLevel.level));
        if (isGroup) {
          // The others by name, then the user.
          final others =
              members.where((m) => m.id != ownId && m.id != hiddenBot).toList()
                ..sort(
                  (a, b) => a.calcDisplayname().toLowerCase().compareTo(
                    b.calcDisplayname().toLowerCase(),
                  ),
                );
          members = [
            ...others.take(10),
            ...members.where((m) => m.id == ownId),
          ];
        } else {
          members = members.take(10).toList();
        }
        if (bridgedDirectChat) members = [];
        final actualMembersCount =
            (room.summary.mInvitedMemberCount ?? 0) +
            (room.summary.mJoinedMemberCount ?? 0) -
            (hiddenBot != null &&
                    room
                            .getState(EventTypes.RoomMember, hiddenBot)
                            ?.asUser(room)
                            .membership ==
                        Membership.join
                ? 1
                : 0);
        final canRequestMoreMembers = members.length < actualMembersCount;
        final displayname = room.chatDisplayname(MatrixLocals(l10n));
        final addMembers = room.isOneToOne ? null : addMembersEntryOf(room);
        final identities = bridgedDirectChat
            ? NetworkIdentity.ofChat(room, MatrixLocals(l10n))
            : const <NetworkIdentity>[];
        final bridgedNetwork = plumbing
            ? null
            : networkLabel ?? identities.firstOrNull?.network;
        final mediaSource = controller.mediaSource;
        final mediaScope = controller.mediaScope;

        void openAddMembers() => context.go(switch (addMembers) {
          AddMembersEntry.invite => '/rooms/${room.id}/invite',
          _ => '/rooms/${room.id}/add-people',
        });

        final cards = <Widget>[
          _Hero(
            controller: controller,
            room: room,
            displayname: displayname,
            canChange: canChange,
            subtitle: isGroup
                ? [
                    if (networkLabel != null) l10n.networkGroup(networkLabel),
                    l10n.countPeople(actualMembersCount),
                  ].join(' · ')
                : null,
          ),
          const SizedBox(height: 24),
          _ActionRow(
            actions: [
              if (addMembers != null)
                _Action(
                  icon: Icons.person_add_alt_1_outlined,
                  label: addMembers == AddMembersEntry.invite
                      ? l10n.invite
                      : l10n.addPeople,
                  onPressed: openAddMembers,
                ),
              _Action(
                icon: Icons.search_rounded,
                label: l10n.search,
                onPressed: () => context.go('/rooms/${room.id}/search'),
              ),
              _Action(
                icon: Icons.photo_library_outlined,
                label: l10n.media,
                onPressed: () => controller.openMediaBrowser(null),
              ),
              if (features.isRelevant(MatrixFeature.customEmotes, room: room))
                _Action(
                  icon: Icons.emoji_emotions_outlined,
                  label: l10n.stickers,
                  onPressed: () =>
                      context.push('/rooms/${room.id}/details/emotes'),
                ),
            ],
          ),
          const SizedBox(height: 24),
          if (mediaSource != null && mediaScope != null) ...[
            ChatMediaCard(
              source: mediaSource,
              scope: mediaScope,
              onOpen: controller.openMediaBrowser,
            ),
            const SizedBox(height: _cardGap),
          ],
          if (bridgedNetwork != null) ...[
            _NetworkCard(network: bridgedNetwork, identities: identities),
            const SizedBox(height: _cardGap),
          ],
          if (canChange(EventTypes.RoomTopic) || room.topic.isNotEmpty) ...[
            _TopicCard(
              controller: controller,
              room: room,
              canEdit: canChange(EventTypes.RoomTopic),
            ),
            const SizedBox(height: _cardGap),
          ],
          _SegmentedGroup(
            children: [
              StreamBuilder(
                stream: controller.pushRuleUpdates(room),
                builder: (context, _) => SwitchListTile.adaptive(
                  secondary: const Icon(Icons.notifications_outlined),
                  title: Text(l10n.notifications),
                  value: room.pushRuleState == PushRuleState.notify,
                  onChanged: (on) => showFutureLoadingDialog(
                    context: context,
                    future: () => room.setPushRuleState(
                      on ? PushRuleState.notify : PushRuleState.mentionsOnly,
                    ),
                  ),
                ),
              ),
              if (!room.isOneToOne && plumbing) ...[
                ListTile(
                  leading: const Icon(Icons.admin_panel_settings_outlined),
                  title: Text(l10n.accessAndVisibility),
                  subtitle: Text(l10n.accessAndVisibilityDescription),
                  trailing: const Icon(Icons.chevron_right_rounded),
                  onTap: () => context.push('/rooms/${room.id}/details/access'),
                ),
                ListTile(
                  leading: const Icon(Icons.tune_outlined),
                  title: Text(l10n.chatPermissions),
                  subtitle: Text(l10n.whoCanPerformWhichAction),
                  trailing: const Icon(Icons.chevron_right_rounded),
                  onTap: () =>
                      context.push('/rooms/${room.id}/details/permissions'),
                ),
              ],
            ],
          ),
          const SizedBox(height: _cardGap),
          _SegmentedGroup(
            children: [
              ListTile(
                iconColor: theme.colorScheme.error,
                textColor: theme.colorScheme.error,
                leading: Icon(
                  ChatDetailsController.deletesForMe(room)
                      ? Icons.delete_outline_rounded
                      : Icons.logout_rounded,
                ),
                title: Text(
                  isGroup
                      ? l10n.leaveGroup
                      : ChatDetailsController.deletesForMe(room)
                      ? l10n.deleteChat
                      : l10n.leave,
                ),
                onTap: controller.leaveGroupAction,
              ),
            ],
          ),
          const SizedBox(height: _cardGap),
          _EncryptionCard(
            room: room,
            bridgedNetwork: bridgedNetwork,
            onTap: plumbing
                ? () => context.go('/rooms/${room.id}/encryption')
                : null,
          ),
          if (!bridgedDirectChat) ...[
            const SizedBox(height: _cardGap),
            GroupMembersBuilder(
              rooms: [if (isGroup) room],
              maxMembers: GroupAvatar.maxLoadedMembers,
              builder: (context, people) => GroupOnlineStatusBuilder(
                client: room.client,
                members: people,
                builder: (context, status) => _MembersCard(
                  header: [
                    isGroup
                        ? l10n.countOtherPeople(max(0, actualMembersCount - 1))
                        : l10n.countParticipants(actualMembersCount),
                    if (status.onlineCount > 0)
                      l10n.countOnline(status.onlineCount),
                  ].join(' · '),
                  addLabel: switch (addMembers) {
                    AddMembersEntry.invite => l10n.invite,
                    AddMembersEntry.addPeople => l10n.addPeople,
                    null => null,
                  },
                  onAdd: openAddMembers,
                  members: [
                    for (final member in members)
                      isGroup
                          ? _groupMember(
                              context,
                              member,
                              plumbing: plumbing,
                              networkSpace: networkSpace,
                              networkLabel: networkLabel,
                              status: status.ofMember(context, member.id),
                            )
                          : ParticipantListItem(member),
                    if (canRequestMoreMembers)
                      ListTile(
                        contentPadding: const EdgeInsets.symmetric(
                          horizontal: 20,
                        ),
                        title: Text(
                          l10n.loadCountMoreParticipants(
                            actualMembersCount - members.length,
                          ),
                        ),
                        onTap: () => context.push(
                          '/rooms/${controller.roomId!}/details/members',
                        ),
                        trailing: const Icon(Icons.chevron_right_rounded),
                      ),
                  ],
                ),
              ),
            ),
          ],
          const SizedBox(height: 32),
        ];

        return Scaffold(
          // Sized from the box constraints, which stay put while scrolling,
          // not from a sliver's, which would rebuild every card each frame.
          body: LayoutBuilder(
            builder: (context, constraints) {
              final inset = max(
                16.0,
                (constraints.maxWidth - maxContentWidth) / 2,
              );
              return CustomScrollView(
                controller: controller.scrollController,
                slivers: [
                  SliverAppBar(
                    pinned: true,
                    leading:
                        controller.widget.embeddedCloseButton ??
                        const Center(child: BackButton()),
                    title: _CollapsedTitle(
                      collapsed: controller.titleCollapsed,
                      room: room,
                      displayname: displayname,
                    ),
                    actions: [
                      if (plumbing && room.canonicalAlias.isNotEmpty)
                        IconButton(
                          tooltip: l10n.share,
                          icon: const Icon(Icons.qr_code_rounded),
                          onPressed: () =>
                              showQrCodeViewer(context, room.canonicalAlias),
                        )
                      else if (plumbing && directChatMatrixID != null)
                        IconButton(
                          tooltip: l10n.share,
                          icon: const Icon(Icons.qr_code_rounded),
                          onPressed: () =>
                              showQrCodeViewer(context, directChatMatrixID),
                        ),
                      if (controller.widget.embeddedCloseButton == null)
                        ChatSettingsPopupMenu(room, false),
                    ],
                  ),
                  SliverPadding(
                    padding: EdgeInsets.symmetric(horizontal: inset),
                    sliver: SliverList.list(children: cards),
                  ),
                ],
              );
            },
          ),
        );
      },
    );
  }
}

/// The space between two cards.
const _cardGap = 12.0;

/// The large avatar, with its photo button for a chat whose photo the user
/// may change, and the name with its edit button.
class _Hero extends StatelessWidget {
  final ChatDetailsController controller;
  final Room room;
  final String displayname;
  final bool Function(String type) canChange;
  final String? subtitle;

  const _Hero({
    required this.controller,
    required this.room,
    required this.displayname,
    required this.canChange,
    required this.subtitle,
  });

  static const avatarSize = 112.0;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final l10n = L10n.of(context);
    final roomAvatar = room.chatAvatar;
    final avatarActions = [
      if (PlatformInfos.isMobile) AvatarAction.camera,
      AvatarAction.file,
      if (room.chatAvatar != null || room.toString().isEmpty)
        AvatarAction.remove,
    ];
    final avatarButtonStyle = IconButton.styleFrom(
      backgroundColor: theme.colorScheme.secondaryContainer,
      foregroundColor: theme.colorScheme.onSecondaryContainer,
      side: BorderSide(color: theme.colorScheme.surface, width: 3),
      fixedSize: const Size.square(44),
    );
    final canRename = !room.isOneToOne && canChange(EventTypes.RoomName);
    final subtitle = this.subtitle;
    return Column(
      children: [
        const SizedBox(height: 8),
        Stack(
          clipBehavior: Clip.none,
          children: [
            Hero(
              tag: controller.widget.embeddedCloseButton != null
                  ? 'embedded_content_banner'
                  : 'content_banner',
              child: GroupAvatar.shows(room)
                  ? GroupAvatar(room: room, name: displayname, size: avatarSize)
                  : Avatar(
                      mxContent: networkPictureOfRoom(room),
                      photo: addressBookPhotoOfRoom(room),
                      name: displayname,
                      size: avatarSize,
                      animated: true,
                      onTap: roomAvatar != null
                          ? () => showDialog(
                              context: context,
                              builder: (_) => MxcImageViewer(roomAvatar),
                            )
                          : null,
                    ),
            ),
            if (!room.isOneToOne && canChange(EventTypes.RoomAvatar))
              Positioned(
                bottom: -4,
                right: -4,
                child: avatarActions.length == 1
                    ? IconButton(
                        style: avatarButtonStyle,
                        tooltip: l10n.editRoomAvatar,
                        onPressed: () =>
                            controller.setAvatarAction(avatarActions.single),
                        icon: const Icon(Icons.photo_camera_outlined, size: 20),
                      )
                    : PopupMenuButton<AvatarAction>(
                        style: avatarButtonStyle,
                        tooltip: l10n.editRoomAvatar,
                        onSelected: controller.setAvatarAction,
                        icon: const Icon(Icons.photo_camera_outlined, size: 20),
                        itemBuilder: (context) => [
                          for (final action in avatarActions)
                            menuRow(
                              value: action,
                              icon: switch (action) {
                                AvatarAction.camera =>
                                  Icons.camera_alt_outlined,
                                AvatarAction.file => Icons.photo_outlined,
                                AvatarAction.remove => Icons.delete_outlined,
                              },
                              label: switch (action) {
                                AvatarAction.camera => l10n.openCamera,
                                AvatarAction.file => l10n.openGallery,
                                AvatarAction.remove => l10n.delete,
                              },
                              destructive: action == AvatarAction.remove,
                            ),
                        ],
                      ),
              ),
          ],
        ),
        const SizedBox(height: 16),
        Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            // Balances the edit button, so the name stays centred.
            if (canRename) const SizedBox(width: 48),
            if (room.allUsersVerified)
              Padding(
                padding: const EdgeInsets.only(right: 6),
                child: Icon(
                  Icons.verified,
                  color: theme.colorScheme.primary,
                  size: 22,
                ),
              ),
            Flexible(
              child: Text(
                displayname,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                textAlign: TextAlign.center,
                style: theme.textTheme.headlineMedium,
              ),
            ),
            if (canRename)
              IconButton(
                tooltip: l10n.editName,
                onPressed: controller.setDisplaynameAction,
                icon: const Icon(Icons.edit_outlined),
              ),
          ],
        ),
        if (subtitle != null)
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Text(
              subtitle,
              textAlign: TextAlign.center,
              style: theme.textTheme.bodyMedium?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
          ),
      ],
    );
  }
}

/// The small avatar and name the app bar shows once the hero has scrolled
/// away, faded in and out. Rebuilds only when it appears or goes.
class _CollapsedTitle extends StatelessWidget {
  final ValueNotifier<bool> collapsed;
  final Room room;
  final String displayname;

  const _CollapsedTitle({
    required this.collapsed,
    required this.room,
    required this.displayname,
  });

  @override
  Widget build(BuildContext context) => ValueListenableBuilder(
    valueListenable: collapsed,
    builder: (context, collapsed, child) => AnimatedSwitcher(
      duration: const Duration(milliseconds: 150),
      layoutBuilder: (current, previous) => Stack(
        alignment: AlignmentDirectional.centerStart,
        children: [...previous, ?current],
      ),
      child: collapsed ? child : const SizedBox.shrink(),
    ),
    child: Row(
      key: const ValueKey('collapsed'),
      spacing: 12,
      children: [
        GroupAvatar.shows(room)
            ? GroupAvatar(room: room, name: displayname, size: 36)
            : Avatar(mxContent: room.chatAvatar, name: displayname, size: 36),
        Flexible(
          child: Text(
            displayname,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
        ),
      ],
    ),
  );
}

class _Action {
  final IconData icon;
  final String label;
  final VoidCallback onPressed;

  const _Action({
    required this.icon,
    required this.label,
    required this.onPressed,
  });
}

/// Pill-shaped tonal buttons in equal columns, each labelled underneath.
class _ActionRow extends StatelessWidget {
  final List<_Action> actions;

  const _ActionRow({required this.actions});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    // At least three columns, so two actions do not stretch into slabs.
    final columns = max(3, actions.length);
    return LayoutBuilder(
      builder: (context, constraints) {
        const gap = 12.0;
        final width = (constraints.maxWidth - gap * (columns - 1)) / columns;
        return Row(
          mainAxisAlignment: MainAxisAlignment.center,
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: gap,
          children: [
            for (final action in actions)
              SizedBox(
                width: width,
                child: Column(
                  spacing: 8,
                  children: [
                    SizedBox(
                      height: 56,
                      width: double.infinity,
                      child: FilledButton.tonal(
                        onPressed: action.onPressed,
                        style: FilledButton.styleFrom(
                          shape: const StadiumBorder(),
                          padding: EdgeInsets.zero,
                        ),
                        child: Semantics(
                          label: action.label,
                          child: Icon(action.icon),
                        ),
                      ),
                    ),
                    ExcludeSemantics(
                      child: Text(
                        action.label,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        textAlign: TextAlign.center,
                        style: theme.textTheme.labelLarge?.copyWith(
                          color: theme.colorScheme.onSurface,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
          ],
        );
      },
    );
  }
}

/// Rows that belong together, each on its own rounded surface: the group
/// rounds its outer corners fully and the inner ones a little, as Material
/// 3 lists of settings do.
class _SegmentedGroup extends StatelessWidget {
  final List<Widget> children;

  const _SegmentedGroup({required this.children});

  static const _outer = Radius.circular(24);
  static const _inner = Radius.circular(6);

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      spacing: 2,
      children: [
        for (var i = 0; i < children.length; i++)
          Material(
            color: theme.colorScheme.surfaceContainer,
            clipBehavior: Clip.antiAlias,
            borderRadius: BorderRadius.vertical(
              top: i == 0 ? _outer : _inner,
              bottom: i == children.length - 1 ? _outer : _inner,
            ),
            child: ListTileTheme.merge(
              contentPadding: const EdgeInsets.symmetric(
                horizontal: 20,
                vertical: 4,
              ),
              child: children[i],
            ),
          ),
      ],
    );
  }
}

/// A rounded card on the surface container colour.
class _Card extends StatelessWidget {
  final Widget child;
  final VoidCallback? onTap;

  const _Card({required this.child, this.onTap});

  @override
  Widget build(BuildContext context) => Material(
    color: Theme.of(context).colorScheme.surfaceContainer,
    clipBehavior: Clip.antiAlias,
    borderRadius: BorderRadius.circular(24),
    child: onTap == null ? child : InkWell(onTap: onTap, child: child),
  );
}

/// The network a bridged chat is on: for a direct chat the person on each
/// network, by number or address, and in any case that the user's server
/// runs the connection to it, not Seam.
class _NetworkCard extends StatelessWidget {
  final String network;
  final List<NetworkIdentity> identities;

  const _NetworkCard({required this.network, required this.identities});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final l10n = L10n.of(context);
    return _Card(
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 8),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (final identity in identities)
              ListTile(
                contentPadding: const EdgeInsets.symmetric(horizontal: 20),
                leading: const Icon(Icons.forum_outlined),
                title: Text(
                  identity.network,
                  style: theme.textTheme.labelLarge?.copyWith(
                    color: theme.colorScheme.primary,
                  ),
                ),
                subtitle: SelectableText(
                  identity.identifier,
                  style: theme.textTheme.bodyLarge,
                ),
              ),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 8, 20, 8),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                spacing: 16,
                children: [
                  Icon(
                    Icons.dns_outlined,
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                  Expanded(
                    child: Text(
                      l10n.bridgedConnectionNote(network),
                      style: theme.textTheme.bodyMedium?.copyWith(
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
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

/// The chat's description, with its edit button for those who may change
/// it.
class _TopicCard extends StatelessWidget {
  final ChatDetailsController controller;
  final Room room;
  final bool canEdit;

  const _TopicCard({
    required this.controller,
    required this.room,
    required this.canEdit,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final l10n = L10n.of(context);
    return _Card(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 8, 8, 16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    l10n.chatDescription,
                    style: theme.textTheme.titleSmall?.copyWith(
                      color: theme.colorScheme.primary,
                    ),
                  ),
                ),
                if (canEdit)
                  IconButton(
                    onPressed: controller.setTopicAction,
                    tooltip: l10n.setChatDescription,
                    icon: const Icon(Icons.edit_outlined),
                  )
                else
                  const SizedBox(height: 48),
              ],
            ),
            Padding(
              padding: const EdgeInsets.only(right: 12),
              child: SelectableLinkify(
                text: room.topic.isEmpty
                    ? l10n.noChatDescriptionYet
                    : room.topic,
                textScaleFactor: MediaQuery.textScalerOf(context).scale(1),
                options: const LinkifyOptions(humanize: false),
                linkStyle: TextStyle(
                  color: theme.colorScheme.primary,
                  decorationColor: theme.colorScheme.primary,
                ),
                style: theme.textTheme.bodyMedium?.copyWith(
                  fontStyle: room.topic.isEmpty
                      ? FontStyle.italic
                      : FontStyle.normal,
                ),
                onOpen: (url) => UrlLauncher(context, url.url).launchUrl(),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// "End-to-end encryption: On" or "Off", and what it means here. A bridged
/// chat's messages are encrypted only as far as the bridge on the user's
/// server, which the text says.
class _EncryptionCard extends StatelessWidget {
  final Room room;
  final String? bridgedNetwork;
  final VoidCallback? onTap;

  const _EncryptionCard({
    required this.room,
    required this.bridgedNetwork,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final l10n = L10n.of(context);
    final on = room.encrypted;
    final network = bridgedNetwork;
    final description = !on
        ? l10n.encryptionOffDescription
        : network != null
        ? l10n.bridgedEncryptionDescription(network)
        : l10n.encryptionOnDescription;
    return _Card(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 16, 20, 16),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: 16,
          children: [
            Icon(
              on ? Icons.lock_outline_rounded : Icons.lock_open_rounded,
              color: theme.colorScheme.onSurfaceVariant,
            ),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                spacing: 4,
                children: [
                  Text.rich(
                    TextSpan(
                      children: [
                        TextSpan(text: '${l10n.endToEndEncryption}: '),
                        TextSpan(
                          text: on
                              ? l10n.encryptionStateOn
                              : l10n.encryptionStateOff,
                          style: TextStyle(
                            color: on
                                ? theme.colorScheme.primary
                                : theme.colorScheme.error,
                          ),
                        ),
                      ],
                    ),
                    style: theme.textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.w400,
                    ),
                  ),
                  Text(
                    description,
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
            ),
            if (onTap != null)
              Icon(
                Icons.chevron_right_rounded,
                color: theme.colorScheme.onSurfaceVariant,
              ),
          ],
        ),
      ),
    );
  }
}

/// The people of the chat under a header with how many there are and, for
/// those who may, a button to add more.
class _MembersCard extends StatelessWidget {
  final String header;
  final String? addLabel;
  final VoidCallback onAdd;
  final List<Widget> members;

  const _MembersCard({
    required this.header,
    required this.addLabel,
    required this.onAdd,
    required this.members,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final addLabel = this.addLabel;
    return _Card(
      child: Padding(
        padding: const EdgeInsets.only(bottom: 8),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 12, 12, 4),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      header,
                      style: theme.textTheme.titleSmall?.copyWith(
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ),
                  if (addLabel != null)
                    TextButton.icon(
                      icon: const Icon(Icons.person_add_alt_1_outlined),
                      label: Text(addLabel),
                      onPressed: onAdd,
                    )
                  else
                    const SizedBox(height: 48),
                ],
              ),
            ),
            ...members,
          ],
        ),
      ),
    );
  }
}

/// A member of a group: "You" with the network for the user; for anyone
/// else their name with their network's badge, and their number or address
/// under it, or their online status when they are online or away. A plain
/// Matrix group shows names and user IDs as elsewhere.
Widget _groupMember(
  BuildContext context,
  User user, {
  required bool plumbing,
  required Room? networkSpace,
  required String? networkLabel,
  required MemberOnlineStatus? status,
}) {
  if (user.id == user.room.client.userID) {
    return ParticipantListItem(
      user,
      name: L10n.of(context).you,
      label: plumbing ? null : networkLabel,
    );
  }
  if (plumbing) return ParticipantListItem(user, status: status);
  return ParticipantListItem(
    user,
    status: status,
    label: MatrixFeatures.handleOf(user.id),
    badge: networkSpace == null
        ? null
        : Tooltip(
            message: networkLabel ?? '',
            child: Avatar(
              mxContent: networkSpace.avatar,
              name: networkLabel,
              size: 16,
              borderRadius: BorderRadius.circular(4),
            ),
          ),
  );
}
