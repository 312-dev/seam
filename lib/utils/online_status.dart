// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/utils/matrix_features.dart';
import 'package:fluffychat/utils/merged_contacts/merged_contact.dart';
import 'package:fluffychat/utils/merged_contacts/model.dart';
import 'package:fluffychat/utils/merged_contacts/network_colors.dart';
import 'package:fluffychat/utils/room_kind.dart';
import 'package:material_ui/material_ui.dart';
import 'package:matrix/matrix.dart';

/// Whose presence a chat's header shows as the online status.
class OnlineStatusSource {
  /// The chat with the person on the network the status comes from.
  final Room room;

  final String userId;

  /// Whether the status is from another network than the one viewed, so
  /// the line under the title has to name it.
  final bool elsewhere;

  const OnlineStatusSource._(this.room, this.userId, {required this.elsewhere});
}

/// Online status of bridged contacts: which networks have one, and what a
/// chat's header shows of it.
abstract class OnlineStatus {
  /// The bridges whose ghosts' presence says whether the person is online,
  /// by bridge ID (see [NetworkColors.bridgeIdOfRoom]). A bridge that does
  /// not know must not be listed: the iMessage bridge can only report
  /// Focus, and would call everyone else online.
  static const supportedNetworks = {'xbox'};

  /// Whether [room] is a one-to-one chat on a network with online status.
  /// The room has to be a portal of a bridge: a plain Matrix user may be
  /// named like a ghost.
  static bool supports(Room room) =>
      room.isOneToOne &&
      MatrixFeatures.forClient(room.client).isBridged(room) &&
      supportedNetworks.contains(NetworkColors.bridgeIdOfRoom(room));

  /// Whether the user can choose where [contact]'s status comes from.
  static bool canChooseFor(MergedContact contact) =>
      !contact.isGroup && contact.rooms.any(supports);

  /// Where the header of a chat gets its online status, or null when it
  /// shows none. [viewed] is the room selected in the network buttons, and
  /// [contact] the merged contact it belongs to, if any, whose
  /// [MergedContactEntry.onlineStatus] can name another room.
  static OnlineStatusSource? sourceFor(Room viewed, MergedContact? contact) {
    if (!viewed.isOneToOne) return null;
    var room = viewed;
    final choice = contact?.entry.onlineStatus;
    if (choice == MergedContactEntry.onlineStatusHidden) return null;
    if (choice != null) room = contact?.roomById(choice) ?? viewed;
    final userId = room.oneToOnePartnerId;
    if (userId == null || !supports(room)) return null;
    return OnlineStatusSource._(
      room,
      userId,
      elsewhere:
          NetworkColors.bridgeIdOfRoom(room) !=
          NetworkColors.bridgeIdOfRoom(viewed),
    );
  }

  /// The colour of the dot for [presence], or null when there is none:
  /// offline, or not known.
  static Color? colorOf(CachedPresence? presence) =>
      switch (presence?.presence) {
        PresenceType.online => Colors.green,
        PresenceType.unavailable => Colors.orange,
        PresenceType.offline || null => null,
      };

  /// The line for [presence], naming [network] when given, or null when
  /// there is none. The game an online person plays is the presence's
  /// status message.
  static String? lineFor(
    L10n l10n,
    CachedPresence? presence, {
    String? network,
  }) {
    switch (presence?.presence) {
      case PresenceType.online:
        final game = _oneLine(presence?.statusMsg ?? '');
        if (game.isNotEmpty) {
          return network == null
              ? l10n.playingGame(game)
              : l10n.playingGameOnNetwork(game, network);
        }
        return network == null
            ? l10n.onlineStatusOnline
            : l10n.onlineStatusOnlineOnNetwork(network);
      case PresenceType.unavailable:
        return network == null
            ? l10n.onlineStatusAway
            : l10n.onlineStatusAwayOnNetwork(network);
      case PresenceType.offline || null:
        return null;
    }
  }

  static final _whitespace = RegExp(r'\s+');

  /// Control characters, and invisible ones that reorder or hide text.
  static final _unprintable = RegExp(
    r'[\u0000-\u001f\u007f-\u009f\u200b\u200e\u200f\u202a-\u202e'
    r'\u2060-\u2069\ufeff]',
  );

  /// [text], which comes from the remote network, as one line.
  static String _oneLine(String text) => text
      .replaceAll(_whitespace, ' ')
      .replaceAll(_unprintable, '')
      .replaceAll(_whitespace, ' ')
      .trim();
}
