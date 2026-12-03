// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

/// The compose screen's lookups: the networks that reach the people in the
/// To field, and the chat the user already has with them, so it shows above
/// the composer and the first message goes there.
library;

import 'dart:ui';

import 'package:fluffychat/utils/bridge_provisioning.dart';
import 'package:fluffychat/utils/merged_contacts/network_colors.dart';
import 'package:fluffychat/utils/merged_contacts/networks.dart';
import 'package:fluffychat/utils/new_chat/add_people.dart' as add_people;
import 'package:fluffychat/utils/new_chat/new_chat_people.dart';
import 'package:fluffychat/utils/new_chat/new_chat_search.dart';
import 'package:fluffychat/utils/new_chat/new_group.dart';
import 'package:fluffychat/utils/room_kind.dart';
import 'package:matrix/matrix.dart';

/// Whether [person] is someone only Matrix reaches: a user from the
/// directory or a typed Matrix ID, with no number, email or network.
bool isMatrixOnlyPerson(NewChatPerson person) =>
    person.chat == null &&
    person.userIds.isNotEmpty &&
    person.phones.isEmpty &&
    person.emails.isEmpty &&
    person.bridgeUsers.isEmpty &&
    person.networks.isEmpty;

/// The direct chat the user already has with [person], newest first as the
/// chat list orders them, a merged contact as one chat: the chat the search
/// found for them, else a direct room a bridge named for them, one with any
/// of their Matrix IDs or ghosts, or one whose number is theirs. Null when
/// there is none, or when [person] is a group chat. [chats] are the
/// user's direct chats ([directChatsOf]), read here when not given.
ExistingChat? existingDirectChatOf(
  Client client,
  NewChatPerson person, {
  List<ExistingChat>? chats,
}) {
  if (person.group) return null;
  final found = person.chat;
  if (found is ExistingChat) return found;
  final userIds = {
    ...person.userIds,
    for (final user in person.bridgeUsers.values) ?user.mxid,
  };
  final roomIds = {
    for (final user in person.bridgeUsers.values) ?user.dmRoomId,
  };
  chats ??= directChatsOf(client);
  bool matches(ExistingChat chat) {
    final rooms = chat.contact?.rooms ?? [chat.room];
    return rooms.any(
      (room) =>
          roomIds.contains(room.id) ||
          userIds.contains(room.directChatMatrixID),
    );
  }

  final byId = chats.where(matches).firstOrNull;
  if (byId != null) return byId;
  if (person.phones.isEmpty) return null;
  return chats
      .where((chat) => person.phones.contains(phoneOfChat(chat)))
      .firstOrNull;
}

/// The user's joined direct chats, newest first as the chat list orders
/// them, a merged contact as one chat.
List<ExistingChat> directChatsOf(Client client) => existingChatsOf(
  client,
  client.rooms
      .where((room) => room.membership == Membership.join && !room.isSpace)
      .toList(),
  (room) => room.directChatMatrixID != null,
);

/// The Matrix IDs of [room]'s people besides the user and [bridge]'s bot,
/// joined or invited, from its member events and its summary's heroes.
/// Null when the summary counts more members than those and the user and
/// bot, so the list is known to be incomplete.
Set<String>? _othersOf(Room room, BridgeInfo bridge) {
  final own = room.client.userID;
  final others = {
    for (final user in room.getParticipants([
      Membership.join,
      Membership.invite,
    ]))
      user.id,
    ...?room.summary.mHeroes,
  }..removeWhere((id) => id == own || id == bridge.bridgeBot);
  final counted =
      (room.summary.mJoinedMemberCount ?? 0) +
      (room.summary.mInvitedMemberCount ?? 0);
  if (counted > others.length + 2) return null;
  return others;
}

/// The most recent group on [bridge] whose people are exactly [members]:
/// one of [bridges]' portals that is not a direct chat, whose other members
/// besides the user and the bridge bot are the members' ghosts. Null when
/// there is none, or when a member's ghost is not known.
Room? existingGroupOf(
  Client client,
  List<BridgeInfo> bridges,
  BridgeInfo bridge,
  List<GroupMember> members,
) {
  final wanted = <String>{};
  for (final member in members) {
    final ghost =
        member.user.mxid ?? member.person.bridgeUsers[bridge.name]?.mxid;
    Logs().i(
      'Group lookup on ${bridge.name}: member user ${redactDigits(member.user.id)}, '
      'resolved ghost ${redactDigits(member.user.mxid)}, '
      'contact ghost ${redactDigits(member.person.bridgeUsers[bridge.name]?.mxid)}',
    );
    if (ghost == null) {
      Logs().i('Group lookup on ${bridge.name}: a member has no ghost');
      return null;
    }
    wanted.add(ghost);
  }
  Logs().i(
    'Group lookup on ${bridge.name}: wanted ${wanted.map(redactDigits).toList()}',
  );
  final matches = client.rooms.where((room) {
    if (room.membership != Membership.join || room.isSpace) return false;
    final roomBridge = add_people.bridgeOfRoom(bridges, room)?.name;
    final loaded = {
      for (final user in room.getParticipants([
        Membership.join,
        Membership.invite,
      ]))
        user.id,
      ...?room.summary.mHeroes,
    };
    // Only rooms on the bridge, or holding one of the ghosts, are worth a
    // line in the log.
    final relevant = roomBridge == bridge.name || wanted.any(loaded.contains);
    String? reason;
    Set<String>? others;
    if (room.directChatMatrixID != null) {
      reason = 'direct chat with ${redactDigits(room.directChatMatrixID)}';
    } else if (roomBridge != bridge.name) {
      reason = 'on bridge $roomBridge';
    } else {
      others = _othersOf(room, bridge);
      if (others == null) {
        reason = 'members not all loaded';
      } else if (others.length != wanted.length ||
          !others.containsAll(wanted)) {
        reason = 'other members differ';
      }
    }
    if (relevant) {
      Logs().i(
        'Group lookup on ${bridge.name}: ${room.id} '
        '${reason == null ? 'matches' : 'rejected, $reason'}; '
        'joined ${room.summary.mJoinedMemberCount}, '
        'invited ${room.summary.mInvitedMemberCount}, '
        'heroes ${room.summary.mHeroes?.length}, '
        'loaded ${loaded.map(redactDigits).toList()}, '
        'others ${others?.map(redactDigits).toList()}',
      );
    }
    return reason == null;
  }).toList();
  if (matches.isEmpty) return null;
  matches.sort(
    (a, b) => b.latestEventReceivedTime.compareTo(a.latestEventReceivedTime),
  );
  return matches.first;
}

/// [text] with each run of five or more digits, such as a phone number in
/// a ghost's Matrix ID, cut to its last two, for the log.
String? redactDigits(String? text) => text?.replaceAllMapped(
  RegExp(r'\d{5,}'),
  (match) =>
      '#' * (match[0]!.length - 2) + match[0]!.substring(match[0]!.length - 2),
);

/// What the user's networks answered about one person in the compose
/// screen's To field, by bridge name.
class PersonReach {
  /// The person on each network that answered: as it knows them, or null
  /// when it does not reach them. A network still being asked, or one that
  /// failed to answer, has no entry.
  final Map<String, BridgeUser?> users = {};

  /// Why each network that failed to answer did.
  final Map<String, String> errors = {};

  /// What each network was asked about the person, which a new direct chat
  /// there starts with.
  final Map<String, String> identifiers = {};

  final Map<String, Future<void>> _asking = {};

  /// Whether [bridge] answered, failed to, or is being asked.
  bool handled(String bridge) =>
      users.containsKey(bridge) ||
      errors.containsKey(bridge) ||
      _asking.containsKey(bridge);

  /// Whether any network is still being asked.
  bool get asking => _asking.isNotEmpty;

  /// Asks [bridge] about the person with [resolve] and records the answer,
  /// or the reason when it fails. A bridge that rejects the identifier
  /// itself counts as one that does not reach them. Completes either way.
  Future<void> ask(String bridge, Future<BridgeUser?> Function() resolve) {
    errors.remove(bridge);
    final future = () async {
      try {
        final user = await resolve();
        users[bridge] = user;
        Logs().i(
          '$bridge resolved a person in the To field: '
          'id ${redactDigits(user?.id)}, ghost ${redactDigits(user?.mxid)}, '
          'chat ${user?.dmRoomId}',
        );
      } catch (e, s) {
        Logs().w('$bridge could not resolve a person in the To field', e, s);
        // A bridge that cannot take this kind of identifier does not reach
        // the person; anything else is a failure to answer.
        if (bridgeRejectsIdentifier(e)) {
          users[bridge] = null;
        } else {
          errors[bridge] = bridgeErrorReason(e);
        }
      }
    }();
    _asking[bridge] = future;
    future.whenComplete(() => _asking.remove(bridge));
    return future;
  }

  /// Completes once no network is being asked.
  Future<void> settled() => Future.wait(_asking.values.toList());
}

/// A network the first person in the compose screen's To field is on, as
/// its network switcher offers it: the direct chat the user has with them
/// there ([room]), or a bridge that reaches them with no chat yet.
class ComposeNetwork {
  /// The user's bridge for the network; null for a chat on none of them,
  /// such as one with a Matrix user.
  final BridgeInfo? bridge;
  final Room? room;

  /// The person as [bridge] knows them, once it answered.
  final BridgeUser? user;

  /// The bridge space the network's chats are in.
  final Room? space;
  final String name;
  final Uri? avatar;

  const ComposeNetwork({
    required this.bridge,
    required this.room,
    required this.user,
    required this.space,
    required this.name,
    required this.avatar,
  });

  String get id => room?.id ?? 'bridge:${bridge?.name}';

  /// Whether the network is one of the user's networks rather than plain
  /// Matrix, so the composer names it.
  bool get isNetwork => bridge != null || space != null;

  /// The network's bubble colour, which the send button takes as in a
  /// merged chat.
  Color? get color => NetworkColors.colorFor(
    room == null ? bridge?.networkId : NetworkColors.bridgeIdOf(room!),
  );
}

/// The space [bridge] puts its chats in: the one its `whoami` names, else
/// the space of any of its chats. Null when there is none.
Room? bridgeSpace(Client client, BridgeInfo bridge) {
  final spaceId = bridge.spaceRoomId;
  final named = spaceId == null ? null : client.getRoomById(spaceId);
  if (named != null) return named;
  final spaces = spacesByChild(client);
  for (final room in client.rooms) {
    if (room.isSpace) continue;
    final space = spaces[room.id];
    if (space == null) continue;
    if (add_people.bridgeOfRoom([bridge], room) != null) return space;
  }
  return null;
}

/// The logo of [bridge]'s network: its space's avatar, as the network
/// switcher shows it, else the bridge's own icon.
Uri? bridgeLogo(Client client, BridgeInfo bridge) =>
    bridgeSpace(client, bridge)?.avatar ?? bridge.icon;

/// [bridge]'s network for a person's row: keyed by its space, so it counts
/// once with the networks of the person's chats, and with the space's logo
/// ([bridgeLogo]). The bridge's own icon is an `mxc://` URI on the bridge
/// developer's server (maunium.net), which a homeserver that does not fetch
/// remote media leaves as a placeholder.
NetworkRef bridgeNetworkRef(Client client, BridgeInfo bridge) {
  final space = bridgeSpace(client, bridge);
  return NetworkRef(
    key: space?.id ?? NetworkRef.ofBridge(bridge).key,
    name: bridge.displayName,
    icon: space?.avatar ?? bridge.icon,
  );
}

/// The rooms of [chat]: every room of a merged contact, newest first, else
/// the chat's room.
List<Room> _roomsOf(ExistingChat? chat) {
  if (chat == null) return const [];
  final contact = chat.contact;
  if (contact == null) return [chat.room];
  return [...contact.rooms]..sort(
    (a, b) => b.latestEventReceivedTime.compareTo(a.latestEventReceivedTime),
  );
}

/// The other person's ghost in [chat]'s room on [bridge], which that bridge
/// can be asked about when nothing else identifies the person. Null when
/// [chat] has no room there.
String? ghostOnBridge(
  List<BridgeInfo> bridges,
  ExistingChat? chat,
  BridgeInfo bridge,
) => _roomsOf(chat)
    .where(
      (room) => add_people.bridgeOfRoom(bridges, room)?.name == bridge.name,
    )
    .firstOrNull
    ?.directChatMatrixID;

/// The networks of [chat] and [reach] for the compose screen's network
/// switcher: one per bridge with a room of [chat] on it or that answered it
/// reaches the person, in the order of [orderBridgesForSwitcher], then each
/// room of [chat] on none of [bridges]. A network's room is [chat]'s room
/// there, else the direct chat its bridge names for the person.
List<ComposeNetwork> composeNetworksOf(
  Client client,
  List<BridgeInfo> bridges,
  ExistingChat? chat,
  PersonReach reach,
  MatrixLocalizations locals,
) {
  final spaces = spacesByChild(client);
  final rooms = _roomsOf(chat);
  final placed = <String>{};
  final networks = <ComposeNetwork>[];
  for (final bridge in orderBridgesForSwitcher(bridges)) {
    final user = reach.users[bridge.name];
    final dmRoomId = user?.dmRoomId;
    final dmRoom = dmRoomId == null ? null : client.getRoomById(dmRoomId);
    // A chat the bridge names for the person counts too, merged or not.
    final room =
        rooms
            .where(
              (room) =>
                  add_people.bridgeOfRoom(bridges, room)?.name == bridge.name,
            )
            .firstOrNull ??
        (dmRoom?.membership == Membership.join ? dmRoom : null);
    if (room == null && user == null) continue;
    if (room != null) placed.add(room.id);
    final space = room != null ? spaces[room.id] : bridgeSpace(client, bridge);
    networks.add(
      ComposeNetwork(
        bridge: bridge,
        room: room,
        user: user,
        space: space,
        name: space?.chatDisplayname(locals) ?? bridge.displayName,
        avatar: space?.avatar ?? bridge.icon,
      ),
    );
  }
  for (final room in rooms) {
    if (placed.contains(room.id)) continue;
    final space = spaces[room.id];
    networks.add(
      ComposeNetwork(
        bridge: null,
        room: room,
        user: null,
        space: space,
        name: networkName(room, space, locals),
        avatar: space?.avatar,
      ),
    );
  }
  return networks;
}

/// The network a conversation with the first person starts on: for a chat
/// with them on one network that the user tapped ([picked], not a merged
/// contact), that chat's network, so it does not turn into another of the
/// person's; else the network the user last talked with them on, by the
/// latest activity in either direction across their chats; else the first
/// of [networks].
ComposeNetwork? defaultComposeNetwork(
  List<ComposeNetwork> networks, {
  ExistingChat? picked,
}) {
  if (picked != null && picked.contact == null) {
    final ofPicked = networks
        .where((network) => network.room?.id == picked.room.id)
        .firstOrNull;
    if (ofPicked != null) return ofPicked;
  }
  return networksByActivity(networks).firstOrNull;
}

/// [networks] with those the user has a chat on first, the one with the
/// latest activity first, then the rest in the order given.
List<ComposeNetwork> networksByActivity(List<ComposeNetwork> networks) {
  final withRooms = networks.where((network) => network.room != null).toList()
    ..sort(
      (a, b) => b.room!.latestEventReceivedTime.compareTo(
        a.room!.latestEventReceivedTime,
      ),
    );
  return [...withRooms, ...networks.where((network) => network.room == null)];
}

/// A network that was asked whether it reaches a person in New Chat's
/// results and does not, or could not say.
class NetworkMiss {
  final BridgeInfo bridge;

  /// Why the bridge failed to answer; null when it answered that it does
  /// not reach them.
  final String? error;

  const NetworkMiss(this.bridge, this.error);
}

/// The networks of one person in New Chat's results, as the network pill
/// at the end of their row shows them, or the row says why none reaches
/// them.
class RowNetworks {
  /// The networks that reach the person, as [networksByActivity] orders
  /// them.
  final List<ComposeNetwork> reachable;

  /// The network a tap on the row starts the conversation on
  /// ([defaultComposeNetwork]).
  final ComposeNetwork? selected;

  /// The networks asked that do not reach the person or failed to answer,
  /// in the switcher's order ([orderBridgesForSwitcher]).
  final List<NetworkMiss> misses;

  /// Whether a network is still being asked about the person.
  final bool checking;

  const RowNetworks({
    required this.reachable,
    required this.selected,
    required this.misses,
    required this.checking,
  });

  /// Whether the network menu has more to offer than the network a tap
  /// starts on: another network that reaches the person, or one that
  /// failed to answer, which can be asked again. A network that answered
  /// that it does not reach them is no option.
  bool get hasOtherOptions =>
      reachable.length >= 2 || misses.any((miss) => miss.error != null);

  /// Whether every network asked answered that it does not reach them.
  bool get noMatch =>
      reachable.isEmpty &&
      !checking &&
      misses.isNotEmpty &&
      misses.every((miss) => miss.error == null);

  /// The networks that failed to answer, while none reaches the person.
  List<NetworkMiss> get failedWithNoMatch => reachable.isEmpty && !checking
      ? [
          for (final miss in misses)
            if (miss.error != null) miss,
        ]
      : const [];
}

/// The networks of [chat] and [reach] for a row of New Chat's results:
/// what [composeNetworksOf] gives the header's switcher once the person is
/// picked, so the row's default is the one a tap starts on. [picked] is the
/// row's own chat. [checking] says whether the networks are still being
/// asked about the person.
RowNetworks networksOfRow(
  Client client,
  List<BridgeInfo> bridges,
  ExistingChat? chat,
  PersonReach reach,
  MatrixLocalizations locals, {
  ExistingChat? picked,
  required bool checking,
}) {
  final networks = composeNetworksOf(
    client,
    bridges,
    chat,
    reach,
    locals,
  ).where((network) => network.isNetwork).toList();
  final reaching = {for (final network in networks) ?network.bridge?.name};
  return RowNetworks(
    reachable: networksByActivity(networks),
    selected: defaultComposeNetwork(networks, picked: picked),
    misses: [
      for (final bridge in orderBridgesForSwitcher(bridges))
        if (!reaching.contains(bridge.name))
          if (reach.errors[bridge.name] case final error?)
            NetworkMiss(bridge, error)
          else if (reach.users.containsKey(bridge.name))
            NetworkMiss(bridge, null),
    ],
    checking: checking,
  );
}
