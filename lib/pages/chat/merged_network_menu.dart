// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pages/chat/add_merged_chat.dart';
import 'package:fluffychat/utils/matrix_features.dart';
import 'package:fluffychat/utils/matrix_sdk_extensions/matrix_locals.dart';
import 'package:fluffychat/utils/merged_contacts/merged_contact.dart';
import 'package:fluffychat/utils/merged_contacts/network_identity.dart';
import 'package:fluffychat/utils/merged_contacts/networks.dart';
import 'package:fluffychat/utils/room_kind.dart';
import 'package:fluffychat/widgets/avatar.dart';
import 'package:fluffychat/widgets/menu_row.dart';
import 'package:material_ui/material_ui.dart';
import 'package:matrix/matrix.dart';

/// One network of a merged contact as menus and chips show it.
class MergedNetwork {
  final Room room;
  final Room? space;
  final String name;

  const MergedNetwork(this.room, this.space, this.name);

  /// The networks of [contact] in its room order.
  static List<MergedNetwork> of(MergedContact contact, MatrixLocals locals) {
    final spaces = spacesByChild(contact.rooms.first.client);
    return [
      for (final room in contact.rooms)
        MergedNetwork(
          room,
          spaces[room.id],
          networkName(room, spaces[room.id], locals),
        ),
    ];
  }

  Widget icon({double size = 20}) => Avatar(
    mxContent: space?.avatar,
    name: name,
    size: size,
    borderRadius: BorderRadius.circular(size / 4),
  );

  /// Who [room] reaches on this network, as the network menu's second line:
  /// in a direct chat the person's phone number, email address or name
  /// there (see [NetworkIdentity.identifierOf]), in a group how many people
  /// it has, the bridge's bot not counted.
  String address(L10n l10n) {
    if (room.isOneToOne) {
      return NetworkIdentity.identifierOf(room, MatrixLocals(l10n));
    }
    final bot = MatrixFeatures.forClient(room.client).bridgeOf(room)?.bot;
    final joined = room.summary.mJoinedMemberCount;
    if (joined == null) {
      return l10n.countParticipants(
        room.getParticipants().where((member) => member.id != bot).length,
      );
    }
    final botJoined =
        bot != null &&
        room.getState(EventTypes.RoomMember, bot)?.content['membership'] ==
            'join';
    return l10n.countParticipants(
      joined + (room.summary.mInvitedMemberCount ?? 0) - (botJoined ? 1 : 0),
    );
  }
}

/// What [showMergedNetworkMenu] returns when "Add network" is picked. No
/// room ID looks like it, as those start with "!".
const addNetworkChoice = 'add-network';

/// Where a network menu [menuHeight] tall opens for [anchorContext]'s
/// widget: 4 dp under it, lined up with its right edge when that is nearer
/// the right of the screen and its left edge otherwise, or 4 dp above it
/// when it does not fit below: in the composer the space below is the
/// keyboard, which showMenu does not keep clear of by itself.
RelativeRect networkMenuPosition(
  BuildContext anchorContext,
  double menuHeight,
) {
  final box = anchorContext.findRenderObject()! as RenderBox;
  final overlay =
      Overlay.of(anchorContext).context.findRenderObject()! as RenderBox;
  final topLeft = box.localToGlobal(Offset.zero, ancestor: overlay);
  const gap = 4.0;
  // Read from the view: a Scaffold that resizes for the keyboard reports no
  // bottom inset to its body.
  final keyboard = MediaQueryData.fromView(
    View.of(anchorContext),
  ).viewInsets.bottom;
  final spaceBelow =
      overlay.size.height - keyboard - (topLeft.dy + box.size.height + gap);
  final top = spaceBelow >= menuHeight
      ? topLeft.dy + box.size.height + gap
      : topLeft.dy - gap - menuHeight;
  return RelativeRect.fromLTRB(
    topLeft.dx,
    top,
    overlay.size.width - topLeft.dx - box.size.width,
    0,
  );
}

/// Opens a menu of [networks] 4 dp under [anchorContext]'s widget, lined up
/// with its right edge when that is nearer the right of the screen and its
/// left edge otherwise, on the app's menu rows ([MenuRows]): each network as
/// its logo, name and who it reaches there (see [MergedNetwork.address]) on
/// a two-line row, [selectedRoomId] checked. With [defaultRoomId]
/// and more than one network, that network's second line ends in
/// "· Default". Returns the picked network's room ID.
///
/// With [locked] (the network is fixed by a message being replied to,
/// edited or answered in a thread) only the selected network can be picked;
/// the others are shown faded, with a line saying why. With
/// [offerAddNetwork] a divider and "Add network", the dashed plus that joins
/// another chat to this one, end the menu; picking it returns
/// [addNetworkChoice]. A [selectedFooter] is a third line in the selected
/// network's row, [selectedFooterHeight] high, such as the address an
/// iMessage chat sends from (see `SendFromLine`).
Future<String?> showMergedNetworkMenu(
  BuildContext anchorContext, {
  required List<MergedNetwork> networks,
  required String selectedRoomId,
  String? defaultRoomId,
  bool locked = false,
  bool offerAddNetwork = false,
  Widget? selectedFooter,
  double selectedFooterHeight = 0,
}) {
  final l10n = L10n.of(anchorContext);
  final theme = Theme.of(anchorContext);
  final menuHeight =
      MenuRows.menuHeight(
        (locked ? 1 : 0) + (offerAddNetwork ? 1 : 0),
        twoLineRows: networks.length,
        dividers: offerAddNetwork ? 1 : 0,
      ) +
      (selectedFooter != null ? selectedFooterHeight : 0);
  final secondLine = theme.textTheme.bodySmall?.copyWith(
    color: theme.colorScheme.onSurfaceVariant,
  );
  return showMenu<String>(
    context: anchorContext,
    // Leaves focus where it is, so opening the menu from the composer does
    // not close the keyboard.
    requestFocus: false,
    position: networkMenuPosition(anchorContext, menuHeight),
    constraints: const BoxConstraints(minWidth: 112, maxWidth: 280),
    items: [
      for (final network in networks)
        PopupMenuItem(
          key: ValueKey('network-${network.room.id}'),
          value: network.room.id,
          height: network.room.id == selectedRoomId && selectedFooter != null
              ? MenuRows.threeLineHeight(selectedFooterHeight)
              : MenuRows.twoLineHeight,
          padding: MenuRows.padding,
          enabled: !locked || network.room.id == selectedRoomId,
          child: MenuRowContent(
            label: network.name,
            leading: Opacity(
              opacity: locked && network.room.id != selectedRoomId ? 0.38 : 1,
              child: network.icon(size: MenuRows.iconSize),
            ),
            subtitle: [
              network.address(l10n),
              if (networks.length > 1 && network.room.id == defaultRoomId)
                l10n.defaultNetwork,
            ].join(' · '),
            footer: network.room.id == selectedRoomId ? selectedFooter : null,
            // Keeps every row the same width whether or not it is checked.
            trailing: SizedBox(
              width: 24,
              child: network.room.id == selectedRoomId
                  ? Icon(
                      Icons.check,
                      size: 20,
                      color: theme.colorScheme.primary,
                    )
                  : null,
            ),
          ),
        ),
      if (locked)
        PopupMenuItem(
          enabled: false,
          height: MenuRows.height,
          padding: MenuRows.padding,
          child: Text(
            l10n.networkFollowsMessage,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: secondLine,
          ),
        ),
      if (offerAddNetwork) ...[
        const PopupMenuDivider(height: MenuRows.dividerHeight),
        menuRow(
          value: addNetworkChoice,
          label: l10n.addNetwork,
          // The dashed plus, in the leading icon's square.
          leading: CustomPaint(
            painter: DashedBorderPainter(
              color: theme.colorScheme.outline,
              radius: BorderRadius.circular(MenuRows.iconSize / 4),
            ),
            child: SizedBox.square(
              dimension: MenuRows.iconSize,
              child: Icon(Icons.add, size: MenuRows.iconSize * 0.75),
            ),
          ),
        ),
      ],
    ],
  );
}
