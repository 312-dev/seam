// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:fluffychat/widgets/group_online_status.dart';
import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:matrix/matrix.dart';

/// Follows who in the group chat of [rooms] is online, once for everything
/// in [child]: its header and each sender in its timeline. What asks here is
/// rebuilt only when what it asked for changed. A chat that is not a group
/// has no [rooms] and follows nobody.
class GroupOnlineStatusScope extends StatelessWidget {
  final Client client;
  final List<Room> rooms;

  /// See [GroupMembersBuilder.maxMembers].
  final int? maxMembers;

  final Widget child;

  const GroupOnlineStatusScope({
    required this.client,
    required this.rooms,
    required this.child,
    this.maxMembers,
    super.key,
  });

  /// How many of the group's people are online.
  static int onlineCountOf(BuildContext context) =>
      _Model.of(context, const _CountAspect())?.status.onlineCount ?? 0;

  /// The members of [room], one of the scope's rooms.
  static List<User> membersOf(BuildContext context, Room room) =>
      _Model.of(context, _MembersAspect(room))?.members[room] ?? const [];

  /// What the member [userId] shows, or null when they show no status.
  static MemberOnlineStatus? ofMember(BuildContext context, String userId) =>
      _Model.of(
        context,
        _MemberAspect(userId),
      )?.status.ofMember(context, userId);

  @override
  Widget build(BuildContext context) => GroupMembersBuilder(
    rooms: rooms,
    maxMembers: maxMembers,
    builder: (context, members) => GroupOnlineStatusBuilder(
      client: client,
      members: members,
      builder: (context, status) =>
          _Model(status: status, members: members, child: child),
    ),
  );
}

sealed class _Aspect {
  const _Aspect();

  bool changed(_Model before, _Model after);
}

class _CountAspect extends _Aspect {
  const _CountAspect();

  @override
  bool changed(_Model before, _Model after) =>
      before.status.onlineCount != after.status.onlineCount;
}

@immutable
class _MembersAspect extends _Aspect {
  final Room room;

  const _MembersAspect(this.room);

  static List<Object> _shown(List<User>? members) => [
    for (final member in members ?? const <User>[]) ...[
      member.id,
      member.calcDisplayname(),
    ],
  ];

  @override
  bool changed(_Model before, _Model after) =>
      !listEquals(_shown(before.members[room]), _shown(after.members[room]));

  @override
  bool operator ==(Object other) =>
      other is _MembersAspect && other.room == room;

  @override
  int get hashCode => room.hashCode;
}

@immutable
class _MemberAspect extends _Aspect {
  final String userId;

  const _MemberAspect(this.userId);

  @override
  bool changed(_Model before, _Model after) =>
      before.status.shownBy(userId) != after.status.shownBy(userId);

  @override
  bool operator ==(Object other) =>
      other is _MemberAspect && other.userId == userId;

  @override
  int get hashCode => userId.hashCode;
}

class _Model extends InheritedModel<_Aspect> {
  final GroupOnlineStatus status;
  final Map<Room, List<User>> members;

  const _Model({
    required this.status,
    required this.members,
    required super.child,
  });

  static _Model? of(BuildContext context, _Aspect aspect) =>
      InheritedModel.inheritFrom<_Model>(context, aspect: aspect);

  @override
  bool updateShouldNotify(_Model oldWidget) => true;

  @override
  bool updateShouldNotifyDependent(
    _Model oldWidget,
    Set<_Aspect> dependencies,
  ) => dependencies.any((aspect) => aspect.changed(oldWidget, this));
}
