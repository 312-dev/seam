// SPDX-FileCopyrightText: 2019-Present Christian Kußowski
// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/utils/matrix_sdk_extensions/matrix_locals.dart';
import 'package:fluffychat/utils/merged_contacts/contact_of_user.dart';
import 'package:fluffychat/utils/merged_contacts/networks.dart';
import 'package:fluffychat/utils/merged_contacts/store.dart';
import 'package:fluffychat/utils/online_status.dart';
import 'package:fluffychat/widgets/merged_contacts/online_status_choice.dart';
import 'package:fluffychat/widgets/online_status_text.dart';
import 'package:fluffychat/widgets/permission_slider_dialog.dart';
import 'package:fluffychat/widgets/presence_builder.dart';
import 'package:material_ui/material_ui.dart';
import 'package:matrix/matrix.dart';

import 'adaptive_dialogs/show_ok_cancel_alert_dialog.dart';
import 'adaptive_dialogs/show_text_input_dialog.dart';
import 'adaptive_dialogs/user_dialog.dart';
import 'avatar.dart';
import 'future_loading_dialog.dart';

Future<void> showMemberActionsPopupMenu({
  required BuildContext context,
  required User user,
  void Function()? onMention,
}) async {
  final l10n = L10n.of(context);
  final scaffoldMessenger = ScaffoldMessenger.of(context);
  final theme = Theme.of(context);
  final displayname = user.calcDisplayname();
  final isMe = user.room.client.userID == user.id;
  final contact = isMe ? null : ContactOfUser.find(user.room.client, user.id);

  final overlay = Overlay.of(context).context.findRenderObject() as RenderBox;

  final button = context.findRenderObject() as RenderBox;

  final position = RelativeRect.fromRect(
    Rect.fromPoints(
      button.localToGlobal(const Offset(0, -65), ancestor: overlay),
      button.localToGlobal(
        button.size.bottomRight(Offset.zero) + const Offset(-50, 0),
        ancestor: overlay,
      ),
    ),
    Offset.zero & overlay.size,
  );

  const defaultPowerLevels = {0, 50, 100, 9007199254740991};

  final action = await showMenu<_MemberActions>(
    context: context,
    position: position,
    items: <PopupMenuEntry<_MemberActions>>[
      PopupMenuItem(
        value: _MemberActions.info,
        child: Row(
          spacing: 12.0,
          children: [
            Avatar(name: displayname, size: 30, mxContent: user.avatarUrl),
            ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 200),
              child: Text(
                displayname,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
          ],
        ),
      ),
      if (contact != null && OnlineStatus.canChooseFor(contact))
        PopupMenuItem(
          value: _MemberActions.onlineStatus,
          child: _MemberStatus(user: user),
        ),
      if (onMention != null)
        PopupMenuItem(
          value: _MemberActions.mention,
          child: Row(
            children: [
              const Icon(Icons.alternate_email_outlined),
              const SizedBox(width: 18),
              Text(L10n.of(context).mention),
            ],
          ),
        ),
      if (user.membership == Membership.knock)
        PopupMenuItem(
          value: _MemberActions.approve,
          child: Row(
            children: [
              const Icon(Icons.how_to_reg_outlined),
              const SizedBox(width: 18),
              Text(L10n.of(context).approve),
            ],
          ),
        ),
      if (user.canChangeUserPowerLevel) ...[
        if (user.powerLevel.level < 100)
          PopupMenuItem(
            value: _MemberActions.makeAdmin,
            child: Row(
              children: [
                const Icon(Icons.admin_panel_settings_outlined),
                const SizedBox(width: 18),
                Text(L10n.of(context).makeAdmin),
              ],
            ),
          ),
        if (user.powerLevel.level < 50)
          PopupMenuItem(
            value: _MemberActions.makeModerator,
            child: Row(
              children: [
                const Icon(Icons.add_moderator_outlined),
                const SizedBox(width: 18),
                Text(L10n.of(context).makeModerator),
              ],
            ),
          ),
        if (user.powerLevel.role == PowerLevelRole.admin)
          PopupMenuItem(
            value: _MemberActions.removeAdmin,
            child: Row(
              children: [
                const Icon(Icons.remove_moderator_outlined),
                const SizedBox(width: 18),
                Text(L10n.of(context).removeAdminRights),
              ],
            ),
          )
        else if (user.powerLevel.role == PowerLevelRole.moderator)
          PopupMenuItem(
            value: _MemberActions.removeModerator,
            child: Row(
              children: [
                const Icon(Icons.remove_moderator_outlined),
                const SizedBox(width: 18),
                Text(L10n.of(context).removeModeratorRights),
              ],
            ),
          ),
      ],
      if (user.canChangeUserPowerLevel ||
          !defaultPowerLevels.contains(user.powerLevel.level))
        PopupMenuItem(
          value: _MemberActions.setPowerLevel,
          enabled: user.canChangeUserPowerLevel,
          child: Row(
            children: [
              const Icon(Icons.manage_accounts_outlined),
              const SizedBox(width: 18),
              Text(
                user.canChangeUserPowerLevel
                    ? L10n.of(context).setPowerLevel
                    : L10n.of(context).powerLevel,
              ),
              if (!defaultPowerLevels.contains(user.powerLevel.level))
                Text(' (${user.powerLevel})'),
            ],
          ),
        ),
      if (user.canKick)
        PopupMenuItem(
          value: _MemberActions.kick,
          child: Row(
            children: [
              Icon(
                Icons.person_remove_outlined,
                color: theme.colorScheme.onErrorContainer,
              ),
              const SizedBox(width: 18),
              Text(
                L10n.of(context).kickFromChat,
                style: TextStyle(color: theme.colorScheme.onErrorContainer),
              ),
            ],
          ),
        ),
      if (user.canBan && user.membership != Membership.ban)
        PopupMenuItem(
          value: _MemberActions.ban,
          child: Row(
            children: [
              Icon(
                Icons.block_outlined,
                color: theme.colorScheme.onErrorContainer,
              ),
              const SizedBox(width: 18),
              Text(
                L10n.of(context).banFromChat,
                style: TextStyle(color: theme.colorScheme.onErrorContainer),
              ),
            ],
          ),
        ),
      if (user.canBan && user.membership == Membership.ban)
        PopupMenuItem(
          value: _MemberActions.unban,
          child: Row(
            children: [
              const Icon(Icons.warning),
              const SizedBox(width: 18),
              Text(L10n.of(context).unbanFromChat),
            ],
          ),
        ),
      if (!isMe)
        PopupMenuItem(
          value: _MemberActions.report,
          child: Row(
            children: [
              Icon(
                Icons.gavel_outlined,
                color: theme.colorScheme.onErrorContainer,
              ),
              const SizedBox(width: 18),
              Text(
                L10n.of(context).reportUser,
                style: TextStyle(color: theme.colorScheme.onErrorContainer),
              ),
            ],
          ),
        ),
    ],
  );
  if (action == null) return;
  if (!context.mounted) return;

  switch (action) {
    case _MemberActions.mention:
      onMention?.call();
      return;
    case _MemberActions.onlineStatus:
      if (contact == null) return;
      await showOnlineStatusSheet(context, user.room.client, contact.id);
      return;
    case _MemberActions.setPowerLevel:
      final power = await showPermissionChooser(
        context,
        currentLevel: user.powerLevel.level,
        maxLevel: user.room.ownPowerLevel.level,
      );
      if (power == null) return;
      if (!context.mounted) return;
      if (power >= 100) {
        final consent = await showOkCancelAlertDialog(
          context: context,
          title: L10n.of(context).areYouSure,
          message: L10n.of(context).makeAdminDescription,
        );
        if (consent != OkCancelResult.ok) return;
        if (!context.mounted) return;
      }
      await showFutureLoadingDialog(
        context: context,
        future: () => user.setPower(power),
      );
      return;
    case _MemberActions.approve:
      await showFutureLoadingDialog(
        context: context,
        future: () => user.room.invite(user.id),
      );
      return;
    case _MemberActions.kick:
      if (await showOkCancelAlertDialog(
            context: context,
            title: l10n.areYouSure,
            okLabel: l10n.yes,
            cancelLabel: l10n.no,
            message: l10n.kickUserDescription,
          ) ==
          OkCancelResult.ok) {
        if (!context.mounted) return;
        await showFutureLoadingDialog(
          context: context,
          future: () => user.kick(),
        );
      }
      return;
    case _MemberActions.ban:
      if (await showOkCancelAlertDialog(
            context: context,
            title: l10n.areYouSure,
            okLabel: l10n.yes,
            cancelLabel: l10n.no,
            message: l10n.banUserDescription,
          ) ==
          OkCancelResult.ok) {
        if (!context.mounted) return;
        await showFutureLoadingDialog(
          context: context,
          future: () => user.ban(),
        );
      }
      return;
    case _MemberActions.report:
      final reason = await showTextInputDialog(
        context: context,
        title: l10n.whyDoYouWantToReportThis,
        okLabel: l10n.report,
        cancelLabel: l10n.cancel,
        hintText: l10n.reason,
      );
      if (reason == null || reason.isEmpty) return;
      if (!context.mounted) return;

      final result = await showFutureLoadingDialog(
        context: context,
        future: () => user.room.client.reportUser(user.id, reason),
      );
      if (result.error != null) return;
      if (!context.mounted) return;
      scaffoldMessenger.showSnackBar(
        SnackBar(content: Text(l10n.contentHasBeenReported)),
      );
      return;
    case _MemberActions.info:
      await UserDialog.show(
        context: context,
        profile: Profile(
          userId: user.id,
          displayName: user.displayName,
          avatarUrl: user.avatarUrl,
        ),
      );
      return;
    case _MemberActions.unban:
      if (await showOkCancelAlertDialog(
            context: context,
            title: l10n.areYouSure,
            okLabel: l10n.yes,
            cancelLabel: l10n.no,
            message: l10n.unbanUserDescription,
          ) ==
          OkCancelResult.ok) {
        if (!context.mounted) return;
        await showFutureLoadingDialog(
          context: context,
          future: () => user.unban(),
        );
      }
    case _MemberActions.makeAdmin:
      if (user.room.ownPowerLevel.level <= 100) {
        final consent = await showOkCancelAlertDialog(
          context: context,
          title: L10n.of(context).areYouSure,
          message: L10n.of(context).makeAdminDescription,
        );
        if (consent != OkCancelResult.ok) return;
        if (!context.mounted) return;
      }
      await showFutureLoadingDialog(
        context: context,
        future: () => user.setPower(100),
      );
    case _MemberActions.makeModerator:
      await showFutureLoadingDialog(
        context: context,
        future: () => user.setPower(50),
      );
    case _MemberActions.removeAdmin:
    case _MemberActions.removeModerator:
      final defaultUserLevel =
          user.room
              .getState(EventTypes.RoomPowerLevels)
              ?.content
              .tryGet<int>('users_default') ??
          0;
      await showFutureLoadingDialog(
        context: context,
        future: () => user.setPower(defaultUserLevel),
      );
  }
}

enum _MemberActions {
  info,
  onlineStatus,
  mention,
  setPowerLevel,
  makeAdmin,
  makeModerator,
  removeAdmin,
  removeModerator,
  kick,
  ban,
  approve,
  unban,
  report,
}

/// The menu row of [user]'s online status: what it is now, with its dot, or
/// only its name when the user chose not to show it or it has no source.
class _MemberStatus extends StatelessWidget {
  final User user;

  const _MemberStatus({required this.user});

  @override
  Widget build(BuildContext context) {
    final l10n = L10n.of(context);
    final room = user.room;
    return ListenableBuilder(
      listenable: MergedContactsStore.forClient(room.client).revision,
      builder: (context, _) {
        final sources = OnlineStatus.sourcesOfMember(
          room,
          user.id,
          ContactOfUser.find(room.client, user.id),
        );
        return PresencesBuilder(
          client: room.client,
          userIds: {for (final source in sources) source.userId},
          builder: (context, presences) {
            final shown = OnlineStatus.pick(sources, presences);
            final from = shown?.source;
            final color = OnlineStatus.colorOf(shown?.presence);
            final line = OnlineStatus.shortLineFor(
              l10n,
              shown?.presence,
              network: from != null && from.elsewhere
                  ? networkName(
                      from.room,
                      spacesByChild(room.client)[from.room.id],
                      MatrixLocals(l10n),
                    )
                  : null,
            );
            return Row(
              children: [
                SizedBox.square(
                  dimension: 24,
                  child: Icon(
                    color == null ? Icons.circle_outlined : Icons.circle,
                    size: 10,
                    color:
                        color ?? Theme.of(context).colorScheme.onSurfaceVariant,
                  ),
                ),
                const SizedBox(width: 18),
                ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 200),
                  child: OnlineStatusText(
                    sources.isEmpty
                        ? (start: '', game: l10n.onlineStatus, end: '')
                        : line ??
                              (
                                start: '',
                                game: l10n.onlineStatusOffline,
                                end: '',
                              ),
                  ),
                ),
              ],
            );
          },
        );
      },
    );
  }
}
