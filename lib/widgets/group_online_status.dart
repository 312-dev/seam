// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';

import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/utils/matrix_features.dart';
import 'package:fluffychat/utils/matrix_sdk_extensions/matrix_locals.dart';
import 'package:fluffychat/utils/merged_contacts/contact_of_user.dart';
import 'package:fluffychat/utils/merged_contacts/networks.dart';
import 'package:fluffychat/utils/merged_contacts/store.dart';
import 'package:fluffychat/utils/online_status.dart';
import 'package:fluffychat/utils/room_kind.dart';
import 'package:fluffychat/widgets/group_avatar.dart';
import 'package:fluffychat/widgets/presence_builder.dart';
import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:matrix/matrix.dart';

/// The joined and invited members of [rooms], by room. Those in memory come
/// first; the full list is asked for once per room, except of rooms with
/// more than [maxMembers] or with an unknown number of members when that is
/// set. With it set the list is only for the online status, and is not asked
/// for while that is off.
class GroupMembersBuilder extends StatefulWidget {
  final List<Room> rooms;
  final int? maxMembers;
  final Widget Function(BuildContext context, Map<Room, List<User>> members)
  builder;

  const GroupMembersBuilder({
    required this.rooms,
    required this.builder,
    this.maxMembers,
    super.key,
  });

  static const memberships = [Membership.join, Membership.invite];

  @override
  State<GroupMembersBuilder> createState() => _GroupMembersBuilderState();
}

class _GroupMembersBuilderState extends State<GroupMembersBuilder> {
  /// Members the server listed that memory may lack, by room and user ID.
  final Map<String, Map<String, User>> _requested = {};

  /// The rooms asked, so each is asked once.
  final Set<String> _asked = {};

  @override
  void initState() {
    super.initState();
    OnlineStatus.changes.addListener(_request);
    _request();
  }

  @override
  void dispose() {
    OnlineStatus.changes.removeListener(_request);
    super.dispose();
  }

  @override
  void didUpdateWidget(covariant GroupMembersBuilder oldWidget) {
    super.didUpdateWidget(oldWidget);
    _request();
  }

  void _request() {
    final ids = {for (final room in widget.rooms) room.id};
    _requested.removeWhere((id, _) => !ids.contains(id));
    _asked.removeWhere((id) => !ids.contains(id));
    final max = widget.maxMembers;
    for (final room in widget.rooms) {
      final count = room.summary.mJoinedMemberCount;
      if (max != null &&
          (!OnlineStatus.isEnabled || count == null || count > max)) {
        continue;
      }
      if (_asked.add(room.id)) unawaited(_load(room));
    }
  }

  Future<void> _load(Room room) async {
    try {
      final members = await room.requestParticipants(
        GroupMembersBuilder.memberships,
        true,
      );
      if (!mounted || !_asked.contains(room.id)) return;
      setState(() => _requested[room.id] = {for (final m in members) m.id: m});
    } catch (e, s) {
      Logs().w('Unable to load the members of ${room.id}', e, s);
    }
  }

  @override
  Widget build(BuildContext context) => widget.builder(context, {
    for (final room in widget.rooms)
      // Memory is current; the server's list fills in who memory lacks.
      room: [
        ...{
          ...?_requested[room.id],
          for (final m in room.getParticipants(GroupMembersBuilder.memberships))
            m.id: m,
        }.values.where(
          (m) => GroupMembersBuilder.memberships.contains(m.membership),
        ),
      ],
  });
}

/// Who in a group is online.
class GroupOnlineStatus {
  final Client _client;
  final _People _people;
  final Map<String, CachedPresence> _presences;

  GroupOnlineStatus._(this._client, this._people, this._presences);

  /// How many people are online, each counted once whichever networks they
  /// are in the group on. Someone away is not online.
  late final int onlineCount = _people.all
      .where(
        (sources) =>
            OnlineStatus.pick(sources, _presences)?.presence.presence ==
            PresenceType.online,
      )
      .length;

  late final Map<String, Room> _spaces = spacesByChild(_client);

  /// What decides what the member [userId] shows, to tell whether it
  /// changed; null when they show nothing.
  Object? shownBy(String userId) {
    final shown = OnlineStatus.pick(
      _people.byMember[userId] ?? const [],
      _presences,
    );
    return shown == null
        ? null
        : (
            shown.presence.presence,
            shown.presence.statusMsg,
            shown.source.room.id,
            shown.source.elsewhere,
          );
  }

  /// What the member [userId] shows, or null when they are not online or
  /// away, or have no status.
  MemberOnlineStatus? ofMember(BuildContext context, String userId) {
    final shown = OnlineStatus.pick(
      _people.byMember[userId] ?? const [],
      _presences,
    );
    if (shown == null) return null;
    final l10n = L10n.of(context);
    final color = OnlineStatus.colorOf(shown.presence);
    final line = OnlineStatus.lineFor(
      l10n,
      shown.presence,
      network: shown.source.elsewhere
          ? networkName(
              shown.source.room,
              _spaces[shown.source.room.id],
              MatrixLocals(l10n),
            )
          : null,
    );
    if (color == null || line == null) return null;
    return (color: color, line: line);
  }
}

/// The dot and the line of a member who is online or away.
typedef MemberOnlineStatus = ({Color color, String line});

/// A group's people: where each one's status comes from, and which one each
/// member is.
class _People {
  final List<List<OnlineStatusSource>> all;
  final Map<String, List<OnlineStatusSource>> byMember;

  const _People(this.all, this.byMember);

  Set<String> get userIds => {
    for (final sources in all)
      for (final source in sources) source.userId,
  };
}

/// Follows the online status of the people in [members], a group's rooms
/// with their members. Members without a source of it cost nothing, and
/// neither do rooms with more than [GroupAvatar.maxLoadedMembers] members,
/// whose people show no status.
class GroupOnlineStatusBuilder extends StatefulWidget {
  final Client client;
  final Map<Room, List<User>> members;
  final Widget Function(BuildContext context, GroupOnlineStatus status) builder;

  const GroupOnlineStatusBuilder({
    required this.client,
    required this.members,
    required this.builder,
    super.key,
  });

  @override
  State<GroupOnlineStatusBuilder> createState() =>
      _GroupOnlineStatusBuilderState();
}

class _GroupOnlineStatusBuilderState extends State<GroupOnlineStatusBuilder> {
  List<Object?>? _key;
  _People _people = const _People([], {});

  /// The people, found again only when what decides them changed: chats
  /// rebuild their header often.
  _People _find() {
    final client = widget.client;
    final store = MergedContactsStore.forClient(client);
    final features = MatrixFeatures.forClient(client);
    final key = [
      store,
      store.revision.value,
      client.accountData['m.direct'],
      features.scannedBridgeCount,
      for (final MapEntry(key: room, value: members)
          in widget.members.entries) ...[
        room,
        room.summary.mJoinedMemberCount,
        features.isBridged(room),
        for (final member in members) ...[member.id, member.membership],
      ],
    ];
    if (listEquals(key, _key)) return _people;
    _key = key;
    return _people = _peopleIn(client, widget.members);
  }

  static _People _peopleIn(Client client, Map<Room, List<User>> rooms) {
    final byPerson = <String, List<OnlineStatusSource>>{};
    final byMember = <String, List<OnlineStatusSource>>{};
    for (final MapEntry(key: room, value: members) in rooms.entries) {
      const max = GroupAvatar.maxLoadedMembers;
      final count = room.summary.mJoinedMemberCount ?? 0;
      if (count > max || members.length > max) continue;
      final skip = {client.userID, ...room.serviceMembers};
      for (final member in members) {
        final id = member.id;
        if (skip.contains(id) ||
            !GroupMembersBuilder.memberships.contains(member.membership)) {
          continue;
        }
        final contact = ContactOfUser.find(client, id);
        // Each member by the network of the room they are in, and the person
        // once.
        final sources = OnlineStatus.sourcesOfMember(room, id, contact);
        byMember[id] = sources;
        byPerson.putIfAbsent(contact?.id ?? id, () => sources);
      }
    }
    return _People([...byPerson.values], byMember);
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    // A contact's networks and chosen provider.
    listenable: MergedContactsStore.forClient(widget.client).revision,
    builder: (context, _) {
      final people = _find();
      return PresencesBuilder(
        client: widget.client,
        userIds: people.userIds,
        builder: (context, presences) => widget.builder(
          context,
          GroupOnlineStatus._(widget.client, people, presences),
        ),
      );
    },
  );
}
