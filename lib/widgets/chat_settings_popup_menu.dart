// SPDX-FileCopyrightText: 2019-Present Christian Kußowski
// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';

import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pages/chat_details/chat_details.dart';
import 'package:fluffychat/pages/chat_list/chat_visibility_actions.dart';
import 'package:fluffychat/utils/matrix_features.dart';
import 'package:fluffychat/widgets/menu_row.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:matrix/matrix.dart';

import 'matrix.dart';

enum ChatPopupMenuActions {
  openInNewWindow,
  details,
  media,
  encryption,
  leave,
  search,
}

class ChatSettingsPopupMenu extends StatefulWidget {
  final Room room;
  final bool displayChatDetails;

  /// Opens the chat details in place of going to [room]'s details page, for
  /// a chat that shows more than [room] (a merged contact).
  final VoidCallback? onChatDetails;

  /// Moves the chat to a window of its own. The menu offers it only when
  /// set.
  final VoidCallback? onOpenInNewWindow;

  /// The linked chat shown, whose media, links and files the menu opens
  /// across all of its rooms; null for [room] alone.
  final String? mergedContactId;

  const ChatSettingsPopupMenu(
    this.room,
    this.displayChatDetails, {
    this.onChatDetails,
    this.onOpenInNewWindow,
    this.mergedContactId,
    super.key,
  });

  @override
  ChatSettingsPopupMenuState createState() => ChatSettingsPopupMenuState();
}

class ChatSettingsPopupMenuState extends State<ChatSettingsPopupMenu> {
  StreamSubscription? notificationChangeSub;

  @override
  void dispose() {
    notificationChangeSub?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    notificationChangeSub ??= Matrix.of(context).client.onSync.stream
        .where(
          (syncUpdate) =>
              syncUpdate.accountData?.any(
                (accountData) => accountData.type == 'm.push_rules',
              ) ??
              false,
        )
        .listen((u) => setState(() {}));
    // A chat bridged to another network has no Matrix encryption settings
    // worth showing, and a one-to-one one is deleted for the user rather
    // than left (see ChatDetailsController.deletesForMe).
    final plumbing = MatrixFeatures.forClient(
      widget.room.client,
    ).isRelevant(MatrixFeature.roomPlumbing, room: widget.room);
    final deletesForMe = ChatDetailsController.deletesForMe(widget.room);
    return Stack(
      alignment: Alignment.center,
      children: [
        const SizedBox.shrink(),
        PopupMenuButton<ChatPopupMenuActions>(
          useRootNavigator: true,
          onSelected: (choice) async {
            switch (choice) {
              case ChatPopupMenuActions.openInNewWindow:
                widget.onOpenInNewWindow?.call();
                break;
              case ChatPopupMenuActions.leave:
                final router = GoRouter.of(context);
                final done = deletesForMe
                    ? await confirmDeleteChatsForMe(context, [widget.room])
                    : await confirmLeaveChats(context, [widget.room]);
                if (done) router.go('/rooms');
                break;
              case ChatPopupMenuActions.details:
                final onChatDetails = widget.onChatDetails;
                if (onChatDetails != null) {
                  onChatDetails();
                } else {
                  _showChatDetails();
                }
                break;
              case ChatPopupMenuActions.search:
                context.go('/rooms/${widget.room.id}/search');
                break;
              case ChatPopupMenuActions.media:
                final contactId = widget.mergedContactId;
                context.push(
                  contactId != null
                      ? '/rooms/contact/$contactId/media'
                      : '/rooms/${widget.room.id}/media',
                );
                break;
              case ChatPopupMenuActions.encryption:
                context.go('/rooms/${widget.room.id}/encryption');
                break;
            }
          },
          itemBuilder: (BuildContext context) => [
            if (widget.onOpenInNewWindow != null)
              menuRow(
                value: ChatPopupMenuActions.openInNewWindow,
                icon: Icons.open_in_new_outlined,
                label: L10n.of(context).openInNewWindow,
              ),
            if (widget.displayChatDetails && widget.room.membership == .join)
              menuRow(
                value: ChatPopupMenuActions.details,
                icon: Icons.info_outline_rounded,
                label: L10n.of(context).chatDetails,
              ),
            if (widget.room.membership case .join || .leave)
              menuRow(
                value: ChatPopupMenuActions.search,
                icon: Icons.search_outlined,
                label: L10n.of(context).search,
              ),
            if (widget.room.membership case .join || .leave)
              menuRow(
                value: ChatPopupMenuActions.media,
                icon: Icons.perm_media_outlined,
                label: L10n.of(context).mediaLinksAndFiles,
              ),
            if (plumbing &&
                (widget.room.membership == Membership.join ||
                    widget.room.membership == Membership.leave))
              menuRow(
                value: ChatPopupMenuActions.encryption,
                icon: Icons.lock_outlined,
                label: L10n.of(context).encryption,
              ),
            menuRow(
              value: ChatPopupMenuActions.leave,
              icon: deletesForMe ? Icons.delete_outlined : Icons.logout,
              label: deletesForMe
                  ? L10n.of(context).deleteChat
                  : L10n.of(context).leave,
              destructive: true,
            ),
          ],
        ),
      ],
    );
  }

  void _showChatDetails() {
    if (GoRouterState.of(context).uri.path.endsWith('/details')) {
      context.go('/rooms/${widget.room.id}');
    } else {
      context.go('/rooms/${widget.room.id}/details');
    }
  }
}
