// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:fluffychat/utils/merged_contacts/contact_identifiers.dart';
import 'package:matrix/matrix.dart';

/// The member of [target] who is the same person as [userId], a member of
/// one of [rooms] (the rooms of a merged chat, each on its own network), or
/// null when [target] has none: [userId] itself when they are in [target]
/// too; else the one member there who shares a phone number or e-mail
/// address with them ([identifiersOf], from their IDs alone when not
/// given); else the one member there with the same name. Members whose
/// state is not in memory are not looked at.
String? sameMemberIn(
  Room target,
  Iterable<Room> rooms,
  String userId, {
  Set<ContactIdentifier> Function(String userId)? identifiersOf,
}) {
  final members = [
    for (final member in target.getParticipants())
      if (member.id != target.client.userID) member,
  ];
  if (members.any((member) => member.id == userId)) return userId;

  Set<ContactIdentifier> identifiers(String id) =>
      identifiersOf?.call(id) ?? identifiersFromUserId(id).toSet();
  final theirs = identifiers(userId);
  if (theirs.isNotEmpty) {
    final sharing = [
      for (final member in members)
        if (identifiers(member.id).any(theirs.contains)) member,
    ];
    if (sharing.length == 1) return sharing.single.id;
  }

  String? name;
  for (final room in rooms) {
    final state = room.getState(EventTypes.RoomMember, userId);
    if (state == null) continue;
    name = normalizeName(state.asUser(room).calcDisplayname());
    break;
  }
  if (name == null || name.isEmpty) return null;
  final named = [
    for (final member in members)
      if (normalizeName(member.calcDisplayname()) == name) member,
  ];
  return named.length == 1 ? named.single.id : null;
}
