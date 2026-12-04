// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:fluffychat/utils/matrix_features.dart';
import 'package:fluffychat/utils/merged_contacts/contact_identifiers.dart';
import 'package:fluffychat/utils/merged_contacts/group_people.dart';
import 'package:fluffychat/utils/merged_contacts/merge_rules.dart';
import 'package:fluffychat/utils/merged_contacts/merged_contact.dart';
import 'package:fluffychat/utils/merged_contacts/networks.dart';
import 'package:fluffychat/utils/merged_contacts/phone_number.dart';
import 'package:fluffychat/utils/merged_contacts/same_groups.dart';
import 'package:fluffychat/utils/merged_contacts/store.dart';
import 'package:fluffychat/utils/merged_contacts/suggester.dart';
import 'package:fluffychat/utils/merged_contacts/suggestion_service.dart';
import 'package:fluffychat/utils/room_kind.dart';
import 'package:matrix/matrix.dart';

/// How the names of two conversations compare.
enum NameMatch {
  same,
  different,

  /// One side has no name that says who it is: none, or a bare number or
  /// address.
  missing,
}

/// How the phone numbers and email addresses of two conversations compare.
enum IdentifierMatch {
  common,
  different,

  /// One side has neither a phone number nor an email address.
  missing,
}

/// Why a chat cannot join a conversation.
enum JoinObstacle {
  /// The conversation already has a room on one of the chat's networks.
  networkTaken,

  /// The chat's own merged contact has two rooms on one network that are
  /// not groups with the same people (see [haveSamePeople]).
  networkTwice,
}

/// What joining one chat to a conversation does and how likely the two are
/// the same, as of when [ChatJoinRules.planFor] made it.
class JoinPlan {
  /// The rooms of the conversation joined to.
  final List<Room> current;

  /// The merged contact [current] is, or null for a single chat.
  final MergedContact? into;

  /// The rooms that join: one chat, or every room of [from].
  final List<Room> incoming;

  /// The other merged contact the chat belongs to, which joins whole.
  final MergedContact? from;

  final bool isGroup;

  /// Why the chat cannot join, or null when it can.
  final JoinObstacle? obstacle;

  /// The network [obstacle] is about.
  final Room? obstacleNetwork;

  final NameMatch names;
  final IdentifierMatch identifiers;

  /// For groups, who is in both, for [ChatJoinRules.suggestions]; null for
  /// one-to-one chats and when a member list is not all in memory.
  final GroupPeople? people;

  /// Whether the user said the two are not the same.
  final bool dismissed;

  const JoinPlan._({
    required this.current,
    required this.into,
    required this.incoming,
    required this.from,
    required this.isGroup,
    required this.obstacle,
    required this.obstacleNetwork,
    required this.names,
    required this.identifiers,
    required this.people,
    required this.dismissed,
  });

  /// Whether nothing speaks for the two being the same. Groups have only
  /// their names to go by.
  bool get isUnlikely =>
      names != NameMatch.same && identifiers != IdentifierMatch.common;

  /// Whether the user is asked before the chat joins: for an unlikely pair,
  /// one the user said is not the same, and a chat that brings the rest of
  /// its merged contact along.
  bool get needsConfirmation => isUnlikely || dismissed || from != null;

  bool _sameRoomsAs(JoinPlan other) =>
      _ids(current).containsAll(_ids(other.current)) &&
      _ids(other.current).containsAll(_ids(current)) &&
      _ids(incoming).containsAll(_ids(other.incoming)) &&
      _ids(other.incoming).containsAll(_ids(incoming));

  static Set<String> _ids(List<Room> rooms) => {for (final r in rooms) r.id};
}

/// The rules for joining any chat the user picks to the conversation of one
/// room, read from the client's rooms and contacts when it is made.
///
/// A chat can be picked when it is joined, bridged (in a network's space),
/// of the same kind (one-to-one or group) and with someone other than the
/// user and the bridge bots. It can join when that leaves the conversation
/// with one room per network, where group rooms with the same people on
/// one network count as one, as [findSameGroups] makes them one
/// conversation. A chat of another merged contact brings all of that
/// contact's rooms, so every one of them has to pass.
class ChatJoinRules {
  final Client client;
  final Room room;
  final MergedContact? into;
  final List<Room> current;

  /// [spacesByChild] of [client].
  final Map<String, Room> spaces;

  final Set<String> _bots;
  late final MergeSuggestionService _suggestions =
      MergeSuggestionService.forClient(client);
  late final MergedContactsStore _store = MergedContactsStore.forClient(client);
  late final Set<String> _dismissed = {
    for (final pair in _store.stored.dismissedSuggestions)
      dismissedPairKey(pair[0], pair[1]),
  };
  late final Set<String> _currentNames = _namesOf(current, into);
  late final Set<ContactIdentifier> _currentIdentifiers = _identifiersOf(
    current,
    into,
  );
  late final PeopleIndex _people = PeopleIndex(
    client,
    spaces: spaces,
    identifiersOf: _suggestions.identifiersOfUser,
    contacts: _store.contacts,
  );

  /// Whether a chat is suggested for the conversation.
  late final bool Function(Room room) isSuggested = mergeCandidateTest(
    client,
    current,
    spaces: spaces,
  );

  ChatJoinRules._(
    this.client,
    this.room,
    this.into,
    this.current,
    this.spaces,
    this._bots,
  );

  /// The rules for the conversation [room] is part of: its merged contact,
  /// else [room] alone.
  factory ChatJoinRules.of(Room room) {
    final client = room.client;
    final into = MergedContact.ofRoom(client, room.id);
    final features = MatrixFeatures.forClient(client);
    return ChatJoinRules._(
      client,
      room,
      into,
      into?.rooms ?? [room],
      spacesByChild(client),
      {for (final room in client.rooms) ?features.bridgeOf(room)?.bot},
    );
  }

  bool get isGroup => room.isGroupChat;

  bool _canPick(Room other) {
    if (other.membership != Membership.join ||
        other.isSpace ||
        spaces[other.id] == null ||
        other.isGroupChat != isGroup) {
      return false;
    }
    final partner = other.oneToOnePartnerId;
    if (partner != null) {
      return partner != client.userID &&
          !_bots.contains(partner) &&
          !_isBridgelessBot(partner, other);
    }
    // Nobody but the user and the bridge bot: a management room, or the
    // user's chat with themselves.
    return other.summary.mJoinedMemberCount == null ||
        other.otherPeopleCount > 0;
  }

  /// Whether [partner] reads as the bot of a bridge that has set up no chat
  /// yet, whose name is then all there is to tell by.
  bool _isBridgelessBot(String partner, Room other) =>
      partner.domain == client.userID?.domain &&
      (partner.localpart?.endsWith('bot') ?? false) &&
      MatrixFeatures.forClient(client).bridgeOf(other) == null;

  /// What joining [other] would do, or null for a chat that cannot be
  /// picked.
  JoinPlan? planFor(Room other) {
    if (current.any((room) => room.id == other.id)) return null;
    final from = MergedContact.ofRoom(client, other.id);
    final incoming = from?.rooms ?? [other];
    if (!incoming.every(_canPick)) return null;

    final taken = {for (final room in current) spaces[room.id]?.id};
    final own = <String, List<Room>>{};
    for (final room in incoming) {
      (own[spaces[room.id]!.id] ??= []).add(room);
    }
    JoinObstacle? obstacle;
    Room? obstacleNetwork;
    for (final room in incoming) {
      final network = spaces[room.id]!;
      final there = own[network.id]!;
      if (taken.contains(network.id)) {
        obstacle = JoinObstacle.networkTaken;
      } else if (there.length > 1 && !haveSamePeople(there)) {
        obstacle = JoinObstacle.networkTwice;
      } else {
        continue;
      }
      obstacleNetwork = network;
      break;
    }

    final names = _namesOf(incoming, from);
    final identifiers = _identifiersOf(incoming, from);
    return JoinPlan._(
      current: current,
      into: into,
      incoming: incoming,
      from: from,
      isGroup: isGroup,
      obstacle: obstacle,
      obstacleNetwork: obstacleNetwork,
      names: _currentNames.isEmpty || names.isEmpty
          ? NameMatch.missing
          : names.any(_currentNames.contains)
          ? NameMatch.same
          : NameMatch.different,
      identifiers: _currentIdentifiers.isEmpty || identifiers.isEmpty
          ? IdentifierMatch.missing
          : identifiers.any(_currentIdentifiers.contains)
          ? IdentifierMatch.common
          : IdentifierMatch.different,
      people: isGroup ? _people.compare(current, incoming) : null,
      dismissed: current.any(
        (a) => incoming.any(
          (b) => _dismissed.contains(dismissedPairKey(a.id, b.id)),
        ),
      ),
    );
  }

  /// The chats suggested for the conversation, as their plans, best first:
  /// those [isSuggested] names (the same phone number, or a group's same
  /// name), then, for a group, other groups it shares people with (see
  /// [GroupPeople.suggests]), most people shared first, then most recent.
  /// [byPeople] tells the second kind. Chats that cannot join are left out;
  /// a merged contact comes once.
  List<({JoinPlan plan, bool byPeople})> suggestions() {
    final seen = <String>{};
    final named = <JoinPlan>[];
    final sharing = <JoinPlan>[];
    for (final (byPeople, found) in [(false, named), (true, sharing)]) {
      if (byPeople && !isGroup) break;
      for (final room in client.rooms) {
        if (seen.contains(room.id)) continue;
        if (!byPeople && !isSuggested(room)) continue;
        final plan = planFor(room);
        if (plan == null || plan.obstacle != null) continue;
        if (byPeople && !(plan.people?.suggests ?? false)) continue;
        seen.addAll(plan.incoming.map((room) => room.id));
        found.add(plan);
      }
    }
    sharing.sort((a, b) {
      final shared = b.people!.both.length.compareTo(a.people!.both.length);
      if (shared != 0) return shared;
      return b.incoming.first.latestEventReceivedTime.compareTo(
        a.incoming.first.latestEventReceivedTime,
      );
    });
    return [
      for (final plan in named) (plan: plan, byPeople: false),
      for (final plan in sharing) (plan: plan, byPeople: true),
    ];
  }

  /// Every chat that can be picked, as its plan: a merged contact once, and
  /// those that cannot join too.
  List<JoinPlan> plans() {
    final seen = <String>{};
    final plans = <JoinPlan>[];
    for (final room in client.rooms) {
      if (seen.contains(room.id)) continue;
      final plan = planFor(room);
      if (plan == null) continue;
      seen.addAll(plan.incoming.map((room) => room.id));
      plans.add(plan);
    }
    return plans;
  }

  Set<String> _namesOf(List<Room> rooms, MergedContact? contact) => {
    for (final name in [
      ?contact?.userName,
      for (final room in rooms) room.chatDisplayname(),
    ])
      if (_saysWho(name)) normalizeName(name),
  };

  static final _letter = RegExp(r'\p{L}', unicode: true);

  /// The words a phone number may be written with ("tel:", "x12").
  static final _phoneWords = RegExp(
    r'(?<!\p{L})(?:tel|extension|ext|x)(?!\p{L})',
    unicode: true,
    caseSensitive: false,
  );

  /// Whether [name] can match another: it names someone rather than being
  /// an address, a number or what an unnamed chat shows.
  bool _saysWho(String name) {
    if (name == const MatrixDefaultLocalizations().emptyChat) return false;
    if (normalizeName(name).isEmpty) return false;
    if (!(isGroup ? _letter.hasMatch(name) : isContactName(name))) return false;
    return normalizePhone(name, defaultRegion: _suggestions.phoneRegion()) ==
            null ||
        _letter.hasMatch(name.replaceAll(_phoneWords, ''));
  }

  Set<ContactIdentifier> _identifiersOf(
    List<Room> rooms,
    MergedContact? contact,
  ) {
    if (isGroup) return const {};
    final stored = ContactIdentifier.fromJson(contact?.entry.identifier);
    return {
      if (stored != null && stored.type != IdentifierType.name) stored,
      for (final room in rooms) ..._suggestions.identifiersOf(room),
    };
  }
}

/// What came of [joinChat].
enum JoinResult {
  joined,

  /// The rooms are no longer those of the plan, or can no longer join.
  /// Nothing was merged.
  changed,
}

/// Carries out [plan], made for the conversation of [room], unless its rooms
/// changed since or can no longer join by [ChatJoinRules]. Returns the result
/// and, once joined, the ID of the merged contact.
///
/// The store merges what it is given, so the check is made here, in the
/// same turn as the store's change.
Future<(JoinResult, String?)> joinChat(Room room, JoinPlan plan) async {
  final now = ChatJoinRules.of(room).planFor(plan.incoming.first);
  if (now == null || now.obstacle != null || !now._sameRoomsAs(plan)) {
    return (JoinResult.changed, null);
  }
  final store = MergedContactsStore.forClient(room.client);
  final incoming = [for (final room in now.incoming) room.id];
  final into = now.into;
  final id = into == null
      ? await store.merge([room.id, ...incoming], undismiss: true)
      : await store.merge(incoming, intoContactId: into.id, undismiss: true);
  return (JoinResult.joined, id);
}
