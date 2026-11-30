// SPDX-FileCopyrightText: 2019-Present Christian Kußowski
// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:fluffychat/config/app_config.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/utils/matrix_features.dart';
import 'package:fluffychat/widgets/group_online_status.dart';
import 'package:fluffychat/widgets/member_actions_popup_menu_button.dart';
import 'package:fluffychat/widgets/presence_dot.dart';
import 'package:material_ui/material_ui.dart';
import 'package:matrix/matrix.dart';

import '../../widgets/avatar.dart';

class ParticipantListItem extends StatelessWidget {
  final User user;

  /// Shown in place of the member's name, such as "You".
  final String? name;

  /// Shown in place of [MatrixFeatures.userLabel] under the name.
  final String? label;

  /// Shown right after the name, such as the member's network.
  final Widget? badge;

  /// The member's online status, shown as a dot on the avatar and in place
  /// of [label]; null for a member who shows none.
  final MemberOnlineStatus? status;

  const ParticipantListItem(
    this.user, {
    this.name,
    this.label,
    this.badge,
    this.status,
    super.key,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    final membershipBatch = switch (user.membership) {
      Membership.ban => L10n.of(context).banned,
      Membership.invite => L10n.of(context).invited,
      Membership.join => null,
      Membership.knock => L10n.of(context).knocking,
      Membership.leave => L10n.of(context).leftTheChat,
    };

    final permissionBatch = switch (user.powerLevel.role) {
      PowerLevelRole.user => null,
      PowerLevelRole.moderator => L10n.of(context).moderator,
      PowerLevelRole.admin => L10n.of(context).admin,
      PowerLevelRole.owner => L10n.of(context).owner,
    };

    final isAdminOrOwner =
        user.powerLevel.role == PowerLevelRole.admin ||
        user.powerLevel.role == PowerLevelRole.owner;

    return ListTile(
      contentPadding: const EdgeInsetsDirectional.only(start: 20, end: 8),
      onTap: () => showMemberActionsPopupMenu(context: context, user: user),
      // The same actions from the overflow menu button, anchored to it.
      trailing: Builder(
        builder: (context) => IconButton(
          tooltip: MaterialLocalizations.of(context).showMenuTooltip,
          icon: const Icon(Icons.more_vert_rounded),
          onPressed: () =>
              showMemberActionsPopupMenu(context: context, user: user),
        ),
      ),
      title: Row(
        children: <Widget>[
          if (user.room.client.userDeviceKeys[user.id]?.masterKey?.verified ==
              true)
            Padding(
              padding: const EdgeInsets.only(right: 2.0),
              child: Icon(
                Icons.verified,
                color: Theme.of(context).colorScheme.primary,
                size: 16,
              ),
            ),
          Expanded(
            child: Row(
              children: [
                Flexible(
                  child: Text(
                    name ?? user.calcDisplayname(),
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                if (badge case final badge?)
                  Padding(
                    padding: const EdgeInsets.only(left: 6),
                    child: badge,
                  ),
              ],
            ),
          ),
          if (permissionBatch != null)
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
              decoration: BoxDecoration(
                color: isAdminOrOwner
                    ? theme.colorScheme.tertiary
                    : theme.colorScheme.tertiaryContainer,
                borderRadius: BorderRadius.circular(AppConfig.borderRadius),
              ),
              child: Text(
                permissionBatch,
                style: theme.textTheme.labelSmall?.copyWith(
                  color: isAdminOrOwner
                      ? theme.colorScheme.onTertiary
                      : theme.colorScheme.onTertiaryContainer,
                ),
              ),
            ),
          membershipBatch == null
              ? const SizedBox.shrink()
              : Container(
                  padding: const EdgeInsets.symmetric(
                    vertical: 4,
                    horizontal: 8,
                  ),
                  margin: const EdgeInsets.symmetric(horizontal: 8),
                  decoration: BoxDecoration(
                    color: theme.colorScheme.secondaryContainer,
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Center(
                    child: Text(
                      membershipBatch,
                      style: theme.textTheme.labelSmall?.copyWith(
                        color: theme.colorScheme.onSecondaryContainer,
                      ),
                    ),
                  ),
                ),
        ],
      ),
      subtitle: Text(
        status?.line ??
            label ??
            MatrixFeatures.forClient(
              user.room.client,
            ).userLabel(user.id, room: user.room),
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
      ),
      leading: Opacity(
        opacity: user.membership == Membership.join ? 1 : 0.5,
        child: PresenceDot(
          color: status?.color,
          child: Avatar(
            mxContent: user.avatarUrl,
            name: user.calcDisplayname(),
            // A ghost's presence counts only where [status] says so.
            presenceUserId:
                MatrixFeatures.forClient(
                  user.room.client,
                ).isBridgeUser(user.id, room: user.room)
                ? null
                : user.stateKey,
          ),
        ),
      ),
    );
  }
}
