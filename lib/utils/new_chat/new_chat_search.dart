// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

/// The search behind New Chat and Add people: the user's chats that match
/// a query (a merged contact once), the people their bridges and phone
/// know, and starting a chat with someone on a network the user picked.
library;

import 'dart:async';

import 'package:fluffychat/pages/chat_list/merged_contact_list.dart';
import 'package:fluffychat/utils/bridge_provisioning.dart';
import 'package:fluffychat/utils/matrix_sdk_extensions/matrix_locals.dart';
import 'package:fluffychat/utils/merged_contacts/contact_identifiers.dart';
import 'package:fluffychat/utils/merged_contacts/merged_contact.dart';
import 'package:fluffychat/utils/merged_contacts/model.dart';
import 'package:fluffychat/utils/merged_contacts/networks.dart';
import 'package:fluffychat/utils/merged_contacts/store.dart';
import 'package:fluffychat/utils/merged_contacts/suggestion_service.dart';
import 'package:fluffychat/utils/new_chat/bridge_directory.dart';
import 'package:fluffychat/utils/new_chat/new_chat_people.dart';
import 'package:fluffychat/utils/new_chat/phone_contacts.dart';
import 'package:fluffychat/utils/room_kind.dart';
import 'package:fluffychat/widgets/merged_contacts/network_badges.dart';
import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:matrix/matrix.dart';

/// A chat the user already has, as a search result.
class ExistingChat {
  /// The chat, or for a merged contact the room that represents it.
  final Room room;

  /// The merged contact [room] belongs to, or null.
  final MergedContact? contact;

  /// The networks (bridge spaces) the chat is on, without repeats.
  final List<Room> networks;

  const ExistingChat({
    required this.room,
    required this.contact,
    required this.networks,
  });

  /// The room a new message goes to: the merged contact's `send_via` room,
  /// else [room].
  Room get sendRoom => contact?.sendViaRoom ?? room;
}

/// [rooms] as the chat list shows them, every merged contact once, for the
/// rooms that pass [keep].
List<ExistingChat> existingChatsOf(
  Client client,
  List<Room> rooms,
  bool Function(Room room) keep,
) {
  final listed = MergedChatList.build(client, rooms, keep);
  final spaces = spacesByChild(client);
  return [
    for (final room in listed.rooms)
      ExistingChat(
        room: room,
        contact: listed.contacts[room.id],
        networks: NetworkBadges.distinctOf(
          listed.contacts[room.id]?.networks(spaces) ?? [spaces[room.id]],
        ),
      ),
  ];
}

/// The joined chats whose name, or whose other person's ID, contains
/// [searchTerm], newest first. Names match as [nameContains] compares them,
/// so a classic Xbox gamertag finds a chat named with the modern one, which
/// the chat list's own search does not. A merged contact is found by its
/// own name or any of its chats' names, and is one entry. [keep] narrows
/// the rooms further, such as to those the user can write in.
///
/// The server's user directory never returns bridged contacts, since
/// Synapse keeps every user in an appservice namespace out of it, so they
/// are only found here.
List<ExistingChat> searchExistingChats(
  Client client,
  String searchTerm,
  MatrixLocals locals, {
  bool Function(Room room)? keep,
}) {
  final needle = searchTerm.toLowerCase();
  final rooms = client.rooms
      .where((room) => room.membership == Membership.join && !room.isSpace)
      .where(keep ?? (_) => true)
      .toList();
  bool namedLike(Room room) =>
      nameContains(room.chatDisplayname(locals), needle);
  bool matches(Room room) =>
      namedLike(room) ||
      (room.directChatMatrixID?.toLowerCase().contains(needle) ?? false);
  final store = MergedContactsStore.forClient(client);
  final named = <String>{
    for (final entry in store.contacts)
      if (MergedContact.resolve(client, entry) case final contact?
          when nameContains(contact.displayName(locals), needle) ||
              contact.rooms.any(namedLike))
        ...entry.rooms,
  };
  return existingChatsOf(
    client,
    rooms,
    (room) => matches(room) || named.contains(room.id),
  );
}

/// The phone number known for [chat]'s other person: the merged contact's
/// stored number, else one a bridge reports for any of its rooms.
String? phoneOfChat(ExistingChat chat) {
  final rooms = chat.contact?.rooms ?? [chat.room];
  final stored = chat.contact?.entry.identifier;
  if (stored?['type'] == IdentifierType.phone.name) {
    final value = stored!['value'] as String?;
    if (value != null) return value;
  }
  final suggestions = MergeSuggestionService.forClient(chat.room.client);
  for (final room in rooms) {
    final phone = suggestions.phoneOf(room)?.value;
    if (phone != null) return phone;
  }
  return null;
}

/// What the people merge ([mergeNewChatPeople]) knows about the other
/// person of [chat].
ChatPersonInput<ExistingChat> chatPersonInput(
  ExistingChat chat,
  MatrixLocals locals,
) {
  final rooms = chat.contact?.rooms ?? [chat.room];
  return ChatPersonInput(
    chat: chat,
    name:
        chat.contact?.displayName(locals) ?? chat.room.chatDisplayname(locals),
    avatar: chat.contact?.avatar ?? chat.room.chatAvatar,
    phone: phoneOfChat(chat),
    userIds: [for (final room in rooms) ?room.directChatMatrixID],
    // A group chat, also one merged with the same group on another
    // network: none of its rooms is a direct chat.
    group: rooms.every((room) => room.directChatMatrixID == null),
    networks: [
      for (final network in chat.networks)
        NetworkRef(
          key: network.id,
          name: network.chatDisplayname(locals),
          icon: network.avatar,
        ),
    ],
  );
}

/// Asks [bridge]'s search for the people it finds for [query]. Answers
/// with no one when the bridge fails, and when [cancel] completes first.
typedef BridgeSearch =
    Future<List<BridgeContactInput>> Function(
      BridgeInfo bridge,
      String query, {
      Future<void>? cancel,
    });

/// The people sources a search merges besides the chats: the bridges'
/// contact lists and searches, and the phone's address book. Each arrives
/// on its own and calls [onChanged].
class NewChatSources {
  final void Function() onChanged;

  NewChatSources({required this.onChanged});

  /// The user's bridges, once their `whoami` answered. Setting them marks
  /// them [bridgesLoaded].
  List<BridgeInfo> get bridges => _bridges;
  set bridges(List<BridgeInfo> value) {
    _bridges = value;
    bridgesLoaded = true;
  }

  List<BridgeInfo> _bridges = const [];

  /// Whether the bridges answered, or there are none to ask, so an empty
  /// [bridges] means the user has no network rather than that the answer
  /// is still coming. A failed answer leaves it false.
  bool bridgesLoaded = false;

  List<BridgeContactInput> bridgeContacts = const [];

  List<PhoneBookEntry> phoneBook = const [];

  /// The sources of people besides the chats, bridge names and
  /// [phoneBookSource], in the order they answered.
  final List<String> _answered = [];

  int _rankOf(String source) {
    final index = _answered.indexOf(source);
    return index < 0 ? _answered.length : index;
  }

  /// Whether to offer reading the phone's contacts.
  bool offerPhoneContacts = false;

  /// The bridges' search, which [load] sets; null while there is none.
  BridgeSearch? searchBridge;

  /// How long typing pauses before [search] asks the bridges.
  static const Duration searchDelay = Duration(milliseconds: 500);

  /// The shortest query [search] asks the bridges about.
  static const int searchMinLength = 3;

  /// The query the bridges are asked about, trimmed; null when none is.
  String? _query;
  Timer? _searchTimer;

  /// Completed to drop the bridges' searches for an older query.
  Completer<void>? _cancelSearch;

  /// What each bridge's search found, by bridge name, with the query it
  /// answered.
  final Map<String, ({String query, List<BridgeContactInput> people})> _found =
      {};

  bool _disposed = false;

  void _changed() {
    if (!_disposed) onChanged();
  }

  /// Starts reading the bridges and, when allowed, the phone's contacts,
  /// and sets [searchBridge].
  Future<void> load(Client client) async {
    final directory = BridgeDirectory.forClient(client);
    if (directory == null) {
      bridges = const [];
      _changed();
    } else {
      loadBridges(directory);
    }
    if (await PhoneContacts.shouldOffer()) {
      offerPhoneContacts = true;
      _changed();
    } else {
      await _loadPhoneBook();
    }
  }

  /// Starts reading [directory]'s bridges and their contact lists, and
  /// sets [searchBridge].
  @visibleForTesting
  void loadBridges(BridgeDirectory directory) {
    searchBridge = directory.search;
    directory.bridges().then((value) {
      bridges = value;
      _changed();
      // A query typed before the bridges answered is asked about now.
      final query = _query;
      if (query != null && !(_searchTimer?.isActive ?? false)) {
        _searchBridges(query);
      }
      // Each bridge's contacts as soon as it answers, below those of the
      // bridges that answered before, so a slow one holds up no other and
      // moves no row already shown.
      for (final bridge in value) {
        directory.contactsOf(bridge).then((contacts) {
          if (_disposed || contacts.isEmpty) return;
          _answered.add(bridge.name);
          bridgeContacts = [...bridgeContacts, ...contacts];
          _changed();
        });
      }
    });
  }

  Future<void> _loadPhoneBook() async {
    final entries = await PhoneContacts.load();
    if (entries.isEmpty) return;
    _answered.add(phoneBookSource);
    phoneBook = entries;
    _changed();
  }

  /// Asks for the contacts permission.
  Future<void> allowPhoneContacts() async {
    final granted = await PhoneContacts.request();
    offerPhoneContacts = false;
    _changed();
    if (granted) await _loadPhoneBook();
  }

  /// Stops offering the phone's contacts for good.
  Future<void> declinePhoneContacts() async {
    offerPhoneContacts = false;
    _changed();
    await PhoneContacts.decline();
  }

  /// Asks the bridges' search about [query], the typed text, once typing
  /// pauses for [searchDelay] and when it is at least [searchMinLength]
  /// characters long. Only the bridges [BridgeDirectory.searchNetworks]
  /// names are asked. A new query drops the searches
  /// for the one before, so an older answer never replaces a newer one.
  /// Each bridge's answer calls [onChanged] on its own.
  void search(String query) {
    final text = query.trim();
    if (text == _query) return;
    _dropSearches();
    if (text.length < searchMinLength) {
      _query = null;
      return;
    }
    _query = text;
    _searchTimer = Timer(searchDelay, () => _searchBridges(text));
  }

  void _searchBridges(String query) {
    final searchBridge = this.searchBridge;
    if (searchBridge == null || bridges.isEmpty) return;
    final cancel = _cancelSearch ??= Completer<void>();
    for (final bridge in bridges) {
      searchBridge(bridge, query, cancel: cancel.future).then((people) {
        if (_disposed || cancel.isCompleted) return;
        _found[bridge.name] = (query: query, people: people);
        _changed();
      });
    }
  }

  /// Stops waiting to search, and drops the searches under way.
  void _dropSearches() {
    _searchTimer?.cancel();
    _searchTimer = null;
    _cancelSearch?.complete();
    _cancelSearch = null;
  }

  /// One row per person for [query] across [chats] and these sources,
  /// with a row for a typed email too when [typedEmail] is set. What a
  /// bridge's search found for an earlier query counts as a listed
  /// contact, kept while it still matches, so a row does not blink out
  /// while the bridge is asked about the next letter.
  List<NewChatPerson<ExistingChat>> people(
    String query,
    List<ChatPersonInput<ExistingChat>> chats, {
    bool typedEmail = false,
  }) {
    final text = query.trim();
    return mergeNewChatPeople(
      query: query,
      chats: chats,
      bridgeContacts: [
        ...bridgeContacts,
        for (final found in _found.values)
          if (found.query != text) ...found.people,
      ],
      foundContacts: [
        for (final found in _found.values)
          if (found.query == text) ...found.people,
      ],
      phoneBook: phoneBook,
      defaultRegion: MergeSuggestionService.defaultPhoneRegion(),
      typedEmail: typedEmail,
      networkOf: networkOf,
      nameOf: nameOf,
      sourceRank: _rankOf,
    );
  }

  /// What the user's chats call a bridge contact's ghost, for a contact the
  /// bridge gives no name; the screens set it to [nameInChats].
  String? Function(String userId) nameOf = _noName;

  static String? _noName(String userId) => null;

  /// The network a bridge contact is on, for the row's logos: by default
  /// the bridge's own icon; the compose screen gives the network's space
  /// and its logo, as the chat list shows them.
  NetworkRef Function(BridgeInfo bridge) networkOf = NetworkRef.ofBridge;

  void dispose() {
    _disposed = true;
    _dropSearches();
  }
}

/// What [client]'s chats call [userId], such as a bridge ghost: the name of
/// the direct chat with them, else their display name in any room. Null
/// when none of these names them ([personName]).
String? nameInChats(Client client, String userId, MatrixLocals locals) {
  for (final room in client.rooms) {
    if (room.directChatMatrixID != userId) continue;
    final name = personName(room.chatDisplayname(locals));
    if (name != null) return name;
  }
  for (final room in client.rooms) {
    final member = room.getState(EventTypes.RoomMember, userId);
    final name = personName(member?.content.tryGet<String>('displayname'));
    if (name != null) return name;
  }
  return null;
}

/// How long [awaitBridgedRoom] waits for a new room to come down the sync.
const Duration newChatRoomTimeout = Duration(seconds: 30);

/// The network a direct chat starts on, with what that bridge resolved the
/// person to and the [identifier] it was asked about.
class StartChatChoice {
  final BridgeInfo bridge;
  final String identifier;
  final BridgeUser resolved;

  const StartChatChoice(this.bridge, this.identifier, this.resolved);
}

/// The room of [choice]: the existing direct chat the bridge reported, or
/// one `create_dm` starts. Waits until the room is on this client and joins
/// it if the bridge only invited the user.
Future<String> startBridgeChat(
  Client client,
  BridgeProvisioning api,
  StartChatChoice choice,
) async {
  final known = choice.resolved.dmRoomId;
  final roomId = known != null && client.getRoomById(known) != null
      ? known
      : await api.createDm(choice.bridge, choice.identifier);
  await awaitBridgedRoom(client, roomId);
  return roomId;
}

/// Waits until [roomId], which a bridge just made, is on this client, and
/// joins it if the bridge only invited the user.
Future<void> awaitBridgedRoom(Client client, String roomId) async {
  if (client.getRoomById(roomId) == null) {
    await client
        .waitForRoomInSync(roomId, join: true, invite: true)
        .timeout(newChatRoomTimeout);
  }
  final room = client.getRoomById(roomId);
  if (room != null && room.membership == Membership.invite) {
    await room.join();
  }
}

/// Adds [roomId] to the merged contact with [person]'s phone number, if
/// there is one, and returns that contact's ID.
Future<String?> addNewChatToMergedContact(
  Client client,
  NewChatPerson person,
  String roomId,
) async {
  final phone = person.phone;
  if (phone == null) return null;
  final store = MergedContactsStore.forClient(client);
  final suggestions = MergeSuggestionService.forClient(client);
  bool hasPhone(MergedContactEntry entry) {
    final stored = entry.identifier;
    if (stored?['type'] == IdentifierType.phone.name &&
        stored?['value'] == phone) {
      return true;
    }
    final contact = MergedContact.resolve(client, entry);
    return contact?.rooms.any(
          (room) => suggestions.phoneOf(room)?.value == phone,
        ) ??
        false;
  }

  final entry = store.contacts.where(hasPhone).firstOrNull;
  if (entry == null) return null;
  if (!entry.rooms.contains(roomId)) {
    try {
      await store.merge([roomId], intoContactId: entry.id);
    } catch (e, s) {
      Logs().w('Unable to add the new chat to its contact', e, s);
      return null;
    }
  }
  return entry.id;
}
