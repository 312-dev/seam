// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';

import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/utils/chat_visibility.dart';
import 'package:fluffychat/utils/matrix_features.dart';
import 'package:fluffychat/utils/quick_actions.dart';
import 'package:fluffychat/widgets/adaptive_dialogs/show_ok_cancel_alert_dialog.dart';
import 'package:fluffychat/widgets/future_loading_dialog.dart';
import 'package:material_ui/material_ui.dart';
import 'package:matrix/matrix.dart';

/// The body of the confirmation before leaving [rooms], or null when they
/// are all invites, which leaving declines.
///
/// Leaving a bridged chat does nothing on its network, where the user
/// stays in the chat, and its bridge may add the user back with the next
/// message, so a bridged chat says so and points to Archive. A Matrix
/// chat says that the others see the user leave.
String? leaveChatsMessage(L10n l10n, List<Room> rooms) {
  final joined = [
    for (final room in rooms)
      if (room.membership != Membership.invite) room,
  ];
  if (joined.isEmpty) return null;
  final bridges = [
    for (final room in joined)
      MatrixFeatures.forClient(room.client).bridgeOf(room),
  ];
  final bridged = bridges.whereType<RoomBridge>().length;
  if (bridged == 0) {
    return joined.length == 1
        ? l10n.archiveRoomDescription
        : l10n.leaveChatsDescription;
  }
  if (bridged < joined.length) return l10n.leaveMixedChatsDescription;
  final network = joined.length == 1 ? bridges.single?.network : null;
  return network != null
      ? l10n.leaveBridgedChatDescription(network)
      : l10n.leaveBridgedChatsDescription;
}

/// Asks, then leaves [rooms] (declining those that are invites). A bridged
/// one-to-one chat is first noted among the left portals (see
/// [LeftPortals]) so that no compose screen asks its bridge about the
/// person again unbidden. Returns whether the rooms were left.
Future<bool> confirmLeaveChats(BuildContext context, List<Room> rooms) async {
  if (rooms.isEmpty) return false;
  final l10n = L10n.of(context);
  final invitesOnly = rooms.every((room) => room.membership == .invite);
  final confirmed = await showOkCancelAlertDialog(
    context: context,
    title: invitesOnly
        ? l10n.areYouSure
        : rooms.length == 1
        ? l10n.leaveChatQuestion
        : l10n.leaveChatsQuestion(rooms.length),
    message: leaveChatsMessage(l10n, rooms),
    okLabel: l10n.leave,
    cancelLabel: l10n.cancel,
    isDestructive: true,
  );
  if (confirmed != OkCancelResult.ok || !context.mounted) return false;
  final client = rooms.first.client;
  final result = await showFutureLoadingDialog(
    context: context,
    future: () async {
      await LeftPortals.record(client, [
        for (final room in rooms)
          if (room.membership == .join) ?LeftPortals.portalOf(room),
      ]);
      for (final room in rooms) {
        await room.leave();
      }
    },
  );
  return result.error == null;
}

/// Asks, then deletes [rooms] for the user only (see
/// [ChatVisibility.deleteForMe]). Returns whether they were deleted.
Future<bool> confirmDeleteChatsForMe(
  BuildContext context,
  List<Room> rooms,
) async {
  if (rooms.isEmpty) return false;
  final l10n = L10n.of(context);
  final single = rooms.length == 1;
  final confirmed = await showOkCancelAlertDialog(
    context: context,
    title: single
        ? l10n.deleteChatForYouQuestion
        : l10n.deleteChatsForYouQuestion(rooms.length),
    message: single
        ? l10n.deleteChatForYouDescription
        : l10n.deleteChatsForYouDescription,
    okLabel: l10n.delete,
    cancelLabel: l10n.cancel,
    isDestructive: true,
  );
  if (confirmed != OkCancelResult.ok || !context.mounted) return false;
  final result = await showFutureLoadingDialog(
    context: context,
    future: () => ChatVisibility.deleteForMe(rooms),
  );
  return result.error == null;
}

/// Archives [rooms] and offers to undo that in a snackbar naming [name],
/// the chat as listed, or the number of chats when it is null. The chats
/// leave the list at once and the change is sent behind (see
/// [QuickActions]); if the server refuses, they come back with a snack bar
/// saying so. [onChanged] runs whenever the rooms change, archived or back.
/// Returns once the snack bar shows, without waiting for the server.
void archiveChatsWithUndo(
  BuildContext context,
  List<Room> rooms, {
  String? name,
  VoidCallback? onChanged,
}) {
  if (rooms.isEmpty) return;
  final l10n = L10n.of(context);
  final messenger = ScaffoldMessenger.of(context);
  final changes = [for (final room in rooms) room.setArchivedQuickly(true)];
  onChanged?.call();
  messenger.showSnackBar(
    SnackBar(
      content: Text(
        name != null
            ? l10n.chatArchived(name)
            : l10n.chatsArchived(rooms.length),
      ),
      // A snack bar with an action stays until dismissed unless told.
      persist: false,
      action: SnackBarAction(
        label: l10n.undo,
        onPressed: () =>
            unarchiveChats(messenger, l10n, rooms, onChanged: onChanged),
      ),
    ),
  );
  unawaited(
    reportQuickActions(messenger, l10n.couldntArchive, changes).then((sent) {
      if (!sent) onChanged?.call();
    }),
  );
}

/// Puts archived [rooms] back in the chat list at once, as
/// [archiveChatsWithUndo] takes them out, saying on [messenger] if the
/// server refuses. [onChanged] runs whenever the rooms change.
Future<void> unarchiveChats(
  ScaffoldMessengerState messenger,
  L10n l10n,
  List<Room> rooms, {
  VoidCallback? onChanged,
}) async {
  final changes = [
    for (final room in rooms)
      if (room.hasArchiveMarker) room.setArchivedQuickly(false),
  ];
  onChanged?.call();
  if (!await reportQuickActions(messenger, l10n.couldntUnarchive, changes)) {
    onChanged?.call();
  }
}
