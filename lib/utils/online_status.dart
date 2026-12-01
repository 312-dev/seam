// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:fluffychat/config/setting_keys.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/utils/matrix_features.dart';
import 'package:fluffychat/utils/merged_contacts/merged_contact.dart';
import 'package:fluffychat/utils/merged_contacts/model.dart';
import 'package:fluffychat/utils/merged_contacts/network_colors.dart';
import 'package:fluffychat/utils/room_kind.dart';
import 'package:material_ui/material_ui.dart';
import 'package:matrix/matrix.dart';

/// Someone's presence on one network.
class OnlineStatusSource {
  /// The chat with the person on the network the status comes from, or the
  /// group they have a status of their own in.
  final Room room;

  final String userId;

  /// Whether the status is from another network than the one viewed, so
  /// the line has to name it.
  final bool elsewhere;

  const OnlineStatusSource._(this.room, this.userId, {required this.elsewhere});
}

/// A line where there is little room. When it does not fit, `game` is cut off
/// and `start` and `end` are not (see OnlineStatusText); a line without a game
/// is all in `game`.
typedef OnlineStatusShortLine = ({String start, String game, String end});

/// Online status of bridged contacts: which networks have one, and what a
/// chat's header and its members show of it.
abstract class OnlineStatus {
  /// Whether the user wants online status at all, others' and their own.
  /// While it is off nobody's presence is asked for or followed
  /// (PresencesBuilder), the choice of a source is not offered
  /// ([canChooseFor]), and the user's own presence is offline
  /// ([ownPresence]).
  static bool get isEnabled => AppSettings.onlineStatus.value;

  static final _changes = ValueNotifier(0);

  /// Fires after [isEnabled] changed.
  static Listenable get changes => _changes;

  static Future<void> setEnabled(bool enabled) async {
    if (enabled == isEnabled) return;
    await AppSettings.onlineStatus.setItem(enabled);
    _changes.value++;
  }

  /// The presence to send with a sync, where the app's lifecycle asks for
  /// [lifecycle]: offline while online status is off.
  static PresenceType? ownPresence(PresenceType? lifecycle) =>
      isEnabled ? lifecycle : PresenceType.offline;

  /// The bridges whose ghosts' presence says whether the person is online,
  /// by bridge ID (see [NetworkColors.bridgeIdOfRoom]). A bridge that does
  /// not know must not be listed: the iMessage bridge can only report
  /// Focus, and would call everyone else online.
  @visibleForTesting
  static Set<String> supportedNetworks = defaultNetworks;

  @visibleForTesting
  static const defaultNetworks = {'xbox'};

  /// Whether [room] is a one-to-one chat on a network with online status.
  /// The room has to be a portal of a bridge: a plain Matrix user may be
  /// named like a ghost.
  static bool supports(Room room) =>
      room.isOneToOne &&
      MatrixFeatures.forClient(room.client).isBridged(room) &&
      supportedNetworks.contains(NetworkColors.bridgeIdOfRoom(room));

  /// Whether the user can choose where [contact]'s status comes from.
  static bool canChooseFor(MergedContact contact) =>
      isEnabled && !contact.isGroup && contact.rooms.any(supports);

  /// Where the online status of the person in [viewed] can come from, best
  /// first for a tie (see [pick]); empty when none is shown. [viewed] is the
  /// room selected in the network buttons, and [contact] the merged contact
  /// it belongs to, if any.
  static List<OnlineStatusSource> sourcesFor(
    Room viewed,
    MergedContact? contact,
  ) {
    if (!viewed.isOneToOne) return const [];
    if (contact != null) return _sourcesOf(contact, viewed);
    final userId = viewed.oneToOnePartnerId;
    if (userId == null || !supports(viewed)) return const [];
    return [OnlineStatusSource._(viewed, userId, elsewhere: false)];
  }

  /// As [sourcesFor], of [userId], a member of [group] who is a person, not
  /// the user or a bridge's bot. [contact] is the one-to-one contact they
  /// are in, if any. Without one their own ghost counts, on a network with
  /// online status.
  static List<OnlineStatusSource> sourcesOfMember(
    Room group,
    String userId,
    MergedContact? contact,
  ) {
    if (contact != null) return _sourcesOf(contact, group);
    final network = NetworkColors.bridgeIdOfUser(userId);
    return supportedNetworks.contains(network) &&
            MatrixFeatures.forClient(group.client).isBridged(group) &&
            NetworkColors.bridgeIdOfRoom(group) == network
        ? [OnlineStatusSource._(group, userId, elsewhere: false)]
        : const [];
  }

  /// The room the user chose for [contact] if they chose one, none if they
  /// chose not to show it, else every room with online status: the one
  /// viewed, then the others on its network, then the contact's order.
  static List<OnlineStatusSource> _sourcesOf(
    MergedContact contact,
    Room viewed,
  ) {
    final choice = contact.entry.onlineStatus;
    if (choice == MergedContactEntry.onlineStatusHidden) return const [];
    final chosen = choice == null ? null : contact.roomById(choice);
    final network = NetworkColors.bridgeIdOfRoom(viewed);
    final here = <OnlineStatusSource>[];
    final elsewhere = <OnlineStatusSource>[];
    for (final room in chosen == null ? contact.rooms : [chosen]) {
      final userId = room.oneToOnePartnerId;
      if (userId == null || !supports(room)) continue;
      final source = OnlineStatusSource._(
        room,
        userId,
        elsewhere: NetworkColors.bridgeIdOfRoom(room) != network,
      );
      if (source.elsewhere) {
        elsewhere.add(source);
      } else if (room.id == viewed.id) {
        here.insert(0, source);
      } else {
        here.add(source);
      }
    }
    return [...here, ...elsewhere];
  }

  /// The one of [sources] that provides a status: online before away, and
  /// the earlier of two alike. Null when nobody there is online or away.
  static ({OnlineStatusSource source, CachedPresence presence})? pick(
    List<OnlineStatusSource> sources,
    Map<String, CachedPresence> presences,
  ) {
    for (final type in [PresenceType.online, PresenceType.unavailable]) {
      for (final source in sources) {
        final presence = presences[source.userId];
        if (presence != null && presence.presence == type) {
          return (source: source, presence: presence);
        }
      }
    }
    return null;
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

  /// As [lineFor], for a chat's header and menus, which have little room: a game
  /// played on another network is set apart, so that it is cut off before
  /// the network.
  static OnlineStatusShortLine? shortLineFor(
    L10n l10n,
    CachedPresence? presence, {
    String? network,
  }) {
    final game = _oneLine(presence?.statusMsg ?? '');
    if (network != null &&
        game.isNotEmpty &&
        presence?.presence == PresenceType.online) {
      // Split where the translation puts the game, whatever it is called.
      const mark = '\u{fffc}';
      final line = l10n.playingGameOnNetwork(mark, network);
      final at = line.indexOf(mark);
      if (at >= 0) {
        return (
          start: line.substring(0, at),
          game: game,
          end: line.substring(at + mark.length),
        );
      }
    }
    final line = lineFor(l10n, presence, network: network);
    return line == null ? null : (start: '', game: line, end: '');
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
