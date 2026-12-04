// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

/// The people New Chat lists for a search: the user's chats, the contacts
/// their bridges list or find for it and the phone's address book, merged
/// so each person is one row, plus a typed phone number (or email) nobody
/// matched.
///
/// Free of Flutter and Matrix SDK types (a chat is the type parameter), so
/// the merge is tested on plain values.
library;

import 'package:fluffychat/utils/bridge_provisioning.dart';
import 'package:fluffychat/utils/merged_contacts/contact_identifiers.dart';
import 'package:fluffychat/utils/merged_contacts/phone_number.dart';

/// A network a person is reachable on, for the row's icons. [key] is the
/// bridge's space room ID when known, so a chat's space and the bridge that
/// owns it count once.
class NetworkRef {
  final String key;
  final String name;
  final Uri? icon;

  const NetworkRef({required this.key, required this.name, this.icon});

  /// The network of [bridge].
  factory NetworkRef.ofBridge(BridgeInfo bridge) => NetworkRef(
    key: bridge.spaceRoomId ?? 'bridge:${bridge.name}',
    name: bridge.displayName,
    icon: bridge.icon,
  );
}

/// A chat the search found, with what is known about its other person.
class ChatPersonInput<C> {
  final C chat;
  final String name;
  final Uri? avatar;
  final String? phone;
  final String? email;

  /// The other person's Matrix ID in each of the chat's rooms.
  final List<String> userIds;
  final List<NetworkRef> networks;

  /// Whether the chat is a group rather than a chat with one person.
  final bool group;

  const ChatPersonInput({
    required this.chat,
    required this.name,
    this.avatar,
    this.phone,
    this.email,
    this.userIds = const [],
    this.networks = const [],
    this.group = false,
  });
}

/// One contact from a bridge's contact list.
class BridgeContactInput {
  final BridgeInfo bridge;
  final BridgeUser user;

  const BridgeContactInput(this.bridge, this.user);
}

/// One entry of the phone's address book. Numbers and emails are as the
/// address book stores them.
class PhoneBookEntry {
  final String name;
  final List<String> phones;
  final List<String> emails;

  const PhoneBookEntry({
    required this.name,
    this.phones = const [],
    this.emails = const [],
  });
}

/// One row of New Chat's results.
class NewChatPerson<C> {
  String name;
  Uri? avatar;

  /// The chat that opens on tap, when the person has one.
  C? chat;

  /// E.164 numbers, without repeats.
  final List<String> phones = [];

  /// Lower-cased emails, without repeats.
  final List<String> emails = [];
  final Set<String> userIds = {};

  /// The person as each bridge that lists them knows them, by bridge name.
  final Map<String, BridgeUser> bridgeUsers = {};
  final List<NetworkRef> networks = [];

  /// Whether the person is in the phone's address book.
  bool inPhoneBook = false;

  /// Whether only the phone's address book knows the person: no chat and
  /// no bridge lists them, so their number has not been to the bridges.
  bool get onlyInPhoneBook =>
      inPhoneBook && chat == null && bridgeUsers.isEmpty;

  /// Whether this row is only the number (or email) typed into the
  /// search.
  bool typed = false;

  /// Whether [chat] is a group chat, which is not one person to add to a
  /// new group.
  bool group = false;

  /// Where the source that first listed the person ranks, for the order of
  /// the people without a chat (see [mergeNewChatPeople]).
  int _sourceRank = 0;

  NewChatPerson(this.name);

  String? get phone => phones.isEmpty ? null : phones.first;
  String? get email => emails.isEmpty ? null : emails.first;

  void _addPhone(String? phone) {
    if (phone != null && !phones.contains(phone)) phones.add(phone);
  }

  void _addEmail(String? email) {
    if (email != null && !emails.contains(email)) emails.add(email);
  }

  void _addNetwork(NetworkRef network) {
    if (!networks.any((known) => known.key == network.key)) {
      networks.add(network);
    }
  }
}

final _phoneLike = RegExp(r'^\+?[\d\s().\-]+$');
final _nonDigit = RegExp(r'\D');
final _email = RegExp(r'^[^@\s]+@[^@\s]+\.[^@\s]+$');

/// The E.164 number [query] is, when it is written as a phone number (only
/// digits, spaces, `+`, `-`, `.` and brackets, with at least seven digits)
/// and [normalizePhone] accepts it. Null for anything else, such as a name
/// or a Matrix ID.
String? typedPhoneNumber(String query, {String defaultRegion = 'US'}) {
  final text = query.trim();
  if (!_phoneLike.hasMatch(text)) return null;
  if (text.replaceAll(_nonDigit, '').length < 7) return null;
  return normalizePhone(text, defaultRegion: defaultRegion);
}

/// Whether [name] contains [needle], a lower-case search, ignoring case
/// and `#` on both sides, so a classic Xbox gamertag ("runnerkid777") finds
/// the modern one ("runnerkid#777").
bool nameContains(String name, String needle) {
  final lower = name.toLowerCase();
  if (lower.contains(needle)) return true;
  final bare = needle.replaceAll('#', '');
  return bare.isNotEmpty && lower.replaceAll('#', '').contains(bare);
}

/// Whether a person with [name], [phones], [emails] and [handles] matches
/// the search [query]: the name, a handle or an email contains it, or, when
/// it has three or more digits, a number contains those digits. The name
/// and handles match as [nameContains] compares them.
bool matchesPersonQuery(
  String query, {
  required String name,
  List<String> phones = const [],
  List<String> emails = const [],
  List<String> handles = const [],
}) {
  final needle = query.trim().toLowerCase();
  if (needle.isEmpty) return false;
  if (nameContains(name, needle) ||
      handles.any((handle) => nameContains(handle, needle))) {
    return true;
  }
  if (emails.any((email) => email.toLowerCase().contains(needle))) {
    return true;
  }
  final digits = needle.replaceAll(_nonDigit, '');
  if (digits.length >= 3 && _phoneLike.hasMatch(needle)) {
    return phones.any(
      (phone) => phone.replaceAll(_nonDigit, '').contains(digits),
    );
  }
  return false;
}

/// The lower-cased email [query] is, when it is written as one. Null for
/// anything else.
String? typedEmailAddress(String query) => _normalizeEmail(query);

/// The handles in a bridge user's [identifiers] that are not a phone number
/// or email, without their scheme: `xbox-gamertag:runnerkid#777` is
/// `runnerkid#777`.
List<String> _handlesOf(List<String> identifiers) {
  final handles = <String>[];
  for (final identifier in identifiers) {
    final colon = identifier.indexOf(':');
    if (colon <= 0) continue;
    final scheme = identifier.substring(0, colon).toLowerCase();
    if (scheme == 'tel' || scheme == 'mailto') continue;
    handles.add(identifier.substring(colon + 1));
  }
  return handles;
}

String? _normalizeEmail(String raw) {
  final email = raw.trim().toLowerCase();
  return _email.hasMatch(email) ? email : null;
}

/// The rows New Chat lists for [query] from the three sources.
///
/// A merged contact is one chat, and so one row with all its networks.
/// Other chats are never joined to each other: chats with the same number
/// on different networks are linked only by the user, in the chat list,
/// so each is a row of its own. A bridge contact joins the chat that is
/// the same account on its network: the chat with its own ghost (the same
/// Matrix ID), else a chat on that bridge's network with the same number
/// or email, as a network may know one person by more than one ID; it
/// gives that chat's row the number and the bridge's entry for it, and
/// keeps rows as they are when the bridges' lists arrive after the chats.
/// Any other bridge contact is a row of its own. An address book entry
/// joins the one row that has its number or email; when several do, as
/// unlinked chats on different networks may, it is a row of its own
/// rather than picking one of them.
///
/// A bridge contact's network is [networkOf] its bridge. Its name is the
/// bridge's, when that names someone ([personName]), else what the user's
/// chats call its ghost ([nameOf]), else its number or email; a contact
/// none of these name is left out rather than shown as a bare label.
///
/// [chats] are already filtered by the caller (the chat list's search);
/// bridge contacts and address book entries are filtered here with
/// [matchesPersonQuery]. [foundContacts] are the people a bridge's search
/// found for [query] itself, which are listed as they are. A person a
/// bridge both lists and found (the same `id`) is one entry, the fuller of
/// the two records ([BridgeUser.fullerWith]).
///
/// People come first, those with a chat in [chats] order, then the rest by
/// name, then the group chats. With [sourceRank], which ranks a source (a
/// bridge's name, or [phoneBookSource]) by when it answered, the rest come
/// in the order of the source that first listed them, then by name: a
/// source that answers late adds its people below the rows already shown. A number typed as [query] that no row has
/// gets a row of its own on top, and so does a typed email when
/// [typedEmail] is set.
List<NewChatPerson<C>> mergeNewChatPeople<C>({
  required String query,
  List<ChatPersonInput<C>> chats = const [],
  List<BridgeContactInput> bridgeContacts = const [],
  List<BridgeContactInput> foundContacts = const [],
  List<PhoneBookEntry> phoneBook = const [],
  String defaultRegion = 'US',
  bool typedEmail = false,
  NetworkRef Function(BridgeInfo bridge) networkOf = NetworkRef.ofBridge,
  String? Function(String userId)? nameOf,
  int Function(String source)? sourceRank,
}) {
  int rank(String source) => sourceRank?.call(source) ?? 0;
  final withChat = <NewChatPerson<C>>[];
  final others = <NewChatPerson<C>>[];
  final byPhone = <String, NewChatPerson<C>>{};
  final byEmail = <String, NewChatPerson<C>>{};
  final byUserId = <String, NewChatPerson<C>>{};

  void index(NewChatPerson<C> person) {
    for (final phone in person.phones) {
      byPhone.putIfAbsent(phone, () => person);
    }
    for (final email in person.emails) {
      byEmail.putIfAbsent(email, () => person);
    }
    for (final userId in person.userIds) {
      byUserId.putIfAbsent(userId, () => person);
    }
  }

  /// The people rows, group chats left out, with any of [phones] or
  /// [emails].
  Set<NewChatPerson<C>> rowsWith(List<String> phones, List<String> emails) => {
    for (final person in [...withChat, ...others])
      if (!person.group &&
          (phones.any(person.phones.contains) ||
              emails.any(person.emails.contains)))
        person,
  };

  for (final input in chats) {
    final person = NewChatPerson<C>(input.name)
      ..chat = input.chat
      ..avatar = input.avatar
      ..group = input.group;
    person._addPhone(input.phone);
    person._addEmail(input.email);
    person.userIds.addAll(input.userIds);
    input.networks.forEach(person._addNetwork);
    withChat.add(person);
    index(person);
  }

  // One entry per bridge and person, and whether the bridge's search found
  // them for this query. Of two equally full records the search's wins,
  // since a bridge refreshes the people it finds.
  final bridgePeople =
      <(String, String), ({BridgeContactInput contact, bool found})>{};
  void collect(BridgeContactInput contact, {required bool found}) {
    final key = (contact.bridge.name, contact.user.id);
    final known = bridgePeople[key];
    bridgePeople[key] = known == null
        ? (contact: contact, found: found)
        : (
            contact: BridgeContactInput(
              contact.bridge,
              contact.user.fullerWith(known.contact.user),
            ),
            found: found || known.found,
          );
  }

  for (final contact in bridgeContacts) {
    collect(contact, found: false);
  }
  for (final contact in foundContacts) {
    collect(contact, found: true);
  }

  for (final (:contact, :found) in bridgePeople.values) {
    final user = contact.user;
    final identifiers = identifiersFromProfileList(
      user.identifiers,
      defaultRegion: defaultRegion,
    );
    final phones = [
      for (final id in identifiers)
        if (id.type == IdentifierType.phone) id.value,
    ];
    final emails = [
      for (final id in identifiers)
        if (id.type == IdentifierType.email) id.value,
    ];
    final mxid = user.mxid;
    final name =
        personName(user.name) ??
        (mxid == null ? null : nameOf?.call(mxid)) ??
        phones.firstOrNull ??
        emails.firstOrNull;
    if (name == null) continue;
    if (!found &&
        !matchesPersonQuery(
          query,
          name: name,
          phones: phones,
          emails: emails,
          handles: _handlesOf(user.identifiers),
        )) {
      continue;
    }
    // Only the same account joins a row: a chat with this ghost, or an
    // entry for it on another of the bridge's lists; else a chat on this
    // bridge's own network with the same number or email, as a network
    // may know one person by more than one ID (Google Messages gives a
    // contact list entry and the chat with them different participants).
    final network = networkOf(contact.bridge);
    var person =
        (user.mxid == null ? null : byUserId[user.mxid]) ??
        withChat
            .where(
              (chat) =>
                  !chat.group &&
                  chat.networks.any((known) => known.key == network.key) &&
                  (phones.any(chat.phones.contains) ||
                      emails.any(chat.emails.contains)),
            )
            .firstOrNull;
    final bridgeRank = rank(contact.bridge.name);
    if (person == null) {
      person = NewChatPerson<C>(name).._sourceRank = bridgeRank;
      others.add(person);
    } else if (bridgeRank < person._sourceRank) {
      person._sourceRank = bridgeRank;
    }
    phones.forEach(person._addPhone);
    emails.forEach(person._addEmail);
    if (user.mxid case final mxid?) person.userIds.add(mxid);
    person.bridgeUsers.putIfAbsent(contact.bridge.name, () => user);
    person._addNetwork(network);
    index(person);
  }

  for (final entry in phoneBook) {
    final phones = <String>[
      for (final raw in entry.phones)
        ?normalizePhone(raw, defaultRegion: defaultRegion),
    ];
    final emails = <String>[
      for (final raw in entry.emails) ?_normalizeEmail(raw),
    ];
    if (phones.isEmpty && emails.isEmpty) continue;
    final name = entry.name.trim().isNotEmpty
        ? entry.name.trim()
        : phones.isNotEmpty
        ? formatPhoneForDisplay(phones.first)
        : emails.first;
    if (!matchesPersonQuery(
      query,
      name: name,
      phones: phones,
      emails: emails,
    )) {
      continue;
    }
    // An entry joins the one row with its number or email; one that
    // several rows share, unlinked chats on different networks, stays a
    // row of its own rather than picking one of them.
    final same = rowsWith(phones, emails);
    final bookRank = rank(phoneBookSource);
    final NewChatPerson<C> person;
    if (same.length == 1) {
      person = same.single;
      if (bookRank < person._sourceRank) person._sourceRank = bookRank;
    } else {
      person = NewChatPerson<C>(name).._sourceRank = bookRank;
      others.add(person);
    }
    person.inPhoneBook = true;
    phones.forEach(person._addPhone);
    emails.forEach(person._addEmail);
    index(person);
  }

  // A row without a chat picture takes a bridge's picture of the person, in
  // the switcher's order of networks: none of them has a chat to say which
  // the user last talked on (see person_photo.dart).
  for (final person in [...withChat, ...others]) {
    if (person.avatar != null) continue;
    for (final bridge in _switcherOrder(person.bridgeUsers.keys)) {
      final picture = person.bridgeUsers[bridge]!.avatarUrl;
      if (picture != null) {
        person.avatar = picture;
        break;
      }
    }
  }

  others.sort((a, b) {
    final bySource = a._sourceRank.compareTo(b._sourceRank);
    if (bySource != 0) return bySource;
    return a.name.toLowerCase().compareTo(b.name.toLowerCase());
  });
  final rows = [...withChat, ...others];
  final typed = typedPhoneNumber(query, defaultRegion: defaultRegion);
  final email = typedEmail ? typedEmailAddress(query) : null;
  return [
    if (typed != null && !byPhone.containsKey(typed))
      NewChatPerson<C>(formatPhoneForDisplay(typed))
        ..typed = true
        .._addPhone(typed),
    if (email != null && !byEmail.containsKey(email))
      NewChatPerson<C>(email)
        ..typed = true
        .._addEmail(email),
    // People before the group chats they are in, which a name finds too.
    ...rows.where((person) => !person.group),
    ...rows.where((person) => person.group),
  ];
}

/// The phone's address book as a source of people (see [mergeNewChatPeople]).
const String phoneBookSource = 'phone book';

/// [bridges] in the order the compose screen's network switcher lists
/// them: iMessage, then Google Messages, then the rest as given.
List<BridgeInfo> orderBridgesForSwitcher(List<BridgeInfo> bridges) {
  final order = _switcherOrder([for (final bridge in bridges) bridge.name]);
  return [for (final name in order) bridges.firstWhere((b) => b.name == name)];
}

/// Bridge [names] in the switcher's order: iMessage, then Google
/// Messages, then the rest as given.
List<String> _switcherOrder(Iterable<String> names) {
  int rank(String name) => switch (name) {
    'imessage' => 0,
    'gmessages' => 1,
    _ => 2,
  };
  final indexed = names.indexed.toList()
    ..sort((a, b) {
      final byRank = rank(a.$2).compareTo(rank(b.$2));
      return byRank != 0 ? byRank : a.$1.compareTo(b.$1);
    });
  return [for (final (_, name) in indexed) name];
}

/// What to pass [bridge]'s `resolve_identifier` and `create_dm` for
/// [person]: when that bridge lists them, their own `id` on a network that
/// takes one ([BridgeLookups.takesUserIds], an xuid on Xbox), else the
/// ghost's Matrix ID; else their phone number, else their email, else the
/// other person's Matrix ID when [person] is a chat with one person on
/// [bridge]'s network. A number or email is passed only where [lookups]
/// says the bridge takes one. Null when there is nothing to try.
String? identifierForBridge(
  NewChatPerson person,
  BridgeInfo bridge, {
  BridgeLookups? lookups,
}) {
  final known = person.bridgeUsers[bridge.name];
  final listed = known == null
      ? null
      : BridgeLookups.takesUserIds(bridge)
      ? known.id
      : known.mxid;
  final onBridge =
      !person.group &&
      person.userIds.length == 1 &&
      person.networks.any(
        (network) => network.key == NetworkRef.ofBridge(bridge).key,
      );
  return listed ??
      (lookups?.phone ?? true ? person.phone : null) ??
      (lookups?.email ?? true ? person.email : null) ??
      (onBridge ? person.userIds.single : null);
}
