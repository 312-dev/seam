// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

/// The people of group chats on different networks matched up, for joining
/// one to the other: who is in both, and who is in only one.
library;

import 'package:fluffychat/utils/matrix_features.dart';
import 'package:fluffychat/utils/merged_contacts/contact_identifiers.dart';
import 'package:fluffychat/utils/merged_contacts/model.dart';
import 'package:fluffychat/utils/merged_contacts/same_groups.dart';
import 'package:fluffychat/utils/merged_contacts/suggester.dart';
import 'package:fluffychat/utils/room_kind.dart';
import 'package:matrix/matrix.dart';

/// Who two group conversations have in common, each person by their
/// display name: in the conversation joined to for [both] and
/// [onlyCurrent], in the joining one for [onlyIncoming]. Names are sorted.
class GroupPeople {
  final List<String> both;
  final List<String> onlyCurrent;
  final List<String> onlyIncoming;

  /// How many people of the current conversation are known on the joining
  /// one's networks: those in [both], and those with a one-to-one chat
  /// there.
  final int knownThere;

  const GroupPeople({
    required this.both,
    required this.onlyCurrent,
    required this.onlyIncoming,
    required this.knownThere,
  });

  /// Whether the two share enough people for the joining one to be
  /// suggested: two or more, or one or more when that is everyone of the
  /// current conversation known on its networks. One shared person alone is
  /// common to many groups; it counts only when no one else could have
  /// been checked.
  bool get suggests =>
      both.length >= 2 || (both.isNotEmpty && both.length >= knownThere);
}

/// Who is the same person across networks: the same user ID, the other
/// people of one-to-one chats merged into one contact, and users who share
/// a phone number or email address ([identifiersOf]). Read from the
/// client's chats and [contacts] when made; group members are added as
/// [compare] meets them.
class PeopleIndex {
  final Client client;

  /// [spacesByChild] of [client]: the network of each bridged chat.
  final Map<String, Room> spaces;

  final Set<ContactIdentifier> Function(String userId) identifiersOf;

  /// Each user's link towards the person they are, a union-find forest.
  final _parent = <String, String>{};

  /// The networks (space IDs) each person has a one-to-one chat on, by the
  /// root of their tree.
  final _networks = <String, Set<String>>{};

  final _byIdentifier = <ContactIdentifier, String>{};

  PeopleIndex(
    this.client, {
    required this.spaces,
    required this.identifiersOf,
    required List<MergedContactEntry> contacts,
  }) {
    for (final room in client.rooms) {
      if (room.membership != Membership.join) continue;
      final network = spaces[room.id]?.id;
      final partner = network == null ? null : room.oneToOnePartnerId;
      if (network == null || partner == null) continue;
      _add(partner);
      _networks[_find(partner)]!.add(network);
    }
    for (final contact in contacts) {
      String? first;
      for (final id in contact.rooms) {
        final partner = client.getRoomById(id)?.oneToOnePartnerId;
        if (partner == null) continue;
        _add(partner);
        if (first == null) {
          first = partner;
        } else {
          _union(first, partner);
        }
      }
    }
  }

  String _find(String userId) {
    var root = userId;
    while (_parent[root] != root) {
      root = _parent[root]!;
    }
    for (var node = userId; node != root;) {
      final next = _parent[node]!;
      _parent[node] = root;
      node = next;
    }
    return root;
  }

  void _union(String a, String b) {
    final rootA = _find(a);
    final rootB = _find(b);
    if (rootA == rootB) return;
    _parent[rootB] = rootA;
    _networks[rootA]!.addAll(_networks.remove(rootB)!);
  }

  void _add(String userId) {
    if (_parent.containsKey(userId)) return;
    _parent[userId] = userId;
    _networks[userId] = {};
    for (final identifier in identifiersOf(userId)) {
      final other = _byIdentifier.putIfAbsent(identifier, () => userId);
      if (other != userId) _union(other, userId);
    }
  }

  /// The people of the group chats [current] and [incoming] matched up, or
  /// null when a member list of either is not all in memory. Two people are
  /// the same when this index says so, else when they have the same name,
  /// one that no one else on their side has.
  GroupPeople? compare(List<Room> current, List<Room> incoming) {
    final myIds = _peopleOf(current);
    final theirIds = _peopleOf(incoming);
    if (myIds == null || theirIds == null) return null;
    // By person only now that every member is in the index: a member added
    // later can join two people found apart.
    final mine = _byPerson(myIds);
    final theirs = _byPerson(theirIds);

    final both = [
      for (final MapEntry(key: root, value: name) in mine.entries)
        if (theirs.containsKey(root)) name,
    ];
    final onlyMine = {
      for (final MapEntry(key: root, value: name) in mine.entries)
        if (!theirs.containsKey(root)) root: name,
    };
    final onlyTheirs = {
      for (final MapEntry(key: root, value: name) in theirs.entries)
        if (!mine.containsKey(root)) root: name,
    };

    final theirNames = _uniqueNames(onlyTheirs);
    _uniqueNames(onlyMine).forEach((name, root) {
      final other = theirNames[name];
      if (other == null) return;
      both.add(onlyMine.remove(root)!);
      onlyTheirs.remove(other);
    });

    final networks = {for (final room in incoming) ?spaces[room.id]?.id};
    final knownElsewhere = onlyMine.keys.where(
      (root) => _networks[root]!.any(networks.contains),
    );
    return GroupPeople(
      both: _sorted(both),
      onlyCurrent: _sorted(onlyMine.values),
      onlyIncoming: _sorted(onlyTheirs.values),
      knownThere: both.length + knownElsewhere.length,
    );
  }

  /// The people of [rooms] besides the user and service members, added to
  /// the index, by user ID with their display name in the first room they
  /// are in; null when a member list is not all in memory.
  Map<String, String>? _peopleOf(List<Room> rooms) {
    final features = MatrixFeatures.forClient(client);
    final people = <String, String>{};
    for (final room in rooms) {
      final ids = groupPeopleOf(room, features.bridgeOf(room)?.bot);
      if (ids == null) return null;
      final service = room.serviceMembers;
      for (final id in ids) {
        if (service.contains(id)) continue;
        _add(id);
        people.putIfAbsent(
          id,
          () => room.unsafeGetUserFromMemoryOrFallback(id).calcDisplayname(),
        );
      }
    }
    return people;
  }

  /// [people] (user ID to name) by the root of each one's tree, under the
  /// name of the first of them.
  Map<String, String> _byPerson(Map<String, String> people) {
    final result = <String, String>{};
    for (final MapEntry(key: id, value: name) in people.entries) {
      result.putIfAbsent(_find(id), () => name);
    }
    return result;
  }

  static final _letter = RegExp(r'\p{L}', unicode: true);

  /// The roots of [people] by their normalised name, for names with a
  /// letter that only one of them has.
  static Map<String, String> _uniqueNames(Map<String, String> people) {
    final byName = <String, String?>{};
    for (final MapEntry(key: root, value: name) in people.entries) {
      final normal = normalizeName(name);
      if (normal.isEmpty || !_letter.hasMatch(normal)) continue;
      byName[normal] = byName.containsKey(normal) ? null : root;
    }
    return {
      for (final MapEntry(key: name, value: root) in byName.entries)
        name: ?root,
    };
  }

  static List<String> _sorted(Iterable<String> names) =>
      names.toList()
        ..sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));
}

/// Short names for [names], for listing people: a person's first name
/// ("Drew" for "Drew Andersen") when no other of [names] starts with it,
/// else the whole name. Names that are no person's name, such as a phone
/// number, stay whole.
Map<String, String> shortPeopleNames(Iterable<String> names) {
  String first(String name) =>
      isContactName(name) ? name.trim().split(RegExp(r'\s+')).first : name;
  final counts = <String, int>{};
  for (final name in names.toSet()) {
    counts.update(first(name), (n) => n + 1, ifAbsent: () => 1);
  }
  return {
    for (final name in names)
      name: counts[first(name)] == 1 ? first(name) : name,
  };
}
