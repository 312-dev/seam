// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:fluffychat/utils/room_kind.dart';
import 'package:matrix/matrix.dart';

import 'merged_contact.dart';
import 'model.dart';
import 'store.dart';

/// The one-to-one contact each person is in, by their user ID on any of its
/// networks: the contact holding the direct chat with exactly that user.
///
/// Built once per change of the contacts or of `m.direct` rather than asked
/// of each room, since a group's members are looked up together and
/// [Room.directChatMatrixID] searches the account's direct chats.
class ContactOfUser {
  final MergedContactsStore _store;
  final int _revision;
  final BasicEvent? _direct;
  final Map<String, (MergedContactEntry, String)> _byUser = {};

  /// Contact rooms `m.direct` does not list, which only their bridge may
  /// call one-to-one. Asked at each lookup: their partner is known once
  /// their members are.
  final List<(MergedContactEntry, String)> _unlisted = [];

  ContactOfUser._(this._store, this._direct)
    : _revision = _store.revision.value {
    final partners = <String, String>{};
    for (final MapEntry(key: user, value: rooms)
        in (_direct?.content ?? const {}).entries) {
      if (rooms is! List) continue;
      for (final room in rooms.whereType<String>()) {
        partners[room] = user;
      }
    }
    for (final contact in _store.contacts) {
      for (final room in contact.rooms) {
        final user = partners[room];
        if (user == null) {
          _unlisted.add((contact, room));
        } else {
          _byUser[user] = (contact, room);
        }
      }
    }
  }

  static final Expando<ContactOfUser> _indexes = Expando();

  static ContactOfUser _of(Client client) {
    final store = MergedContactsStore.forClient(client);
    final direct = client.accountData['m.direct'];
    final known = _indexes[client];
    if (known != null &&
        known._store == store &&
        known._revision == store.revision.value &&
        identical(known._direct, direct)) {
      return known;
    }
    return _indexes[client] = ContactOfUser._(store, direct);
  }

  /// The contact [userId] is in on [client], or null for someone without
  /// one.
  static MergedContact? find(Client client, String userId) {
    final index = _of(client);
    bool isWith(String roomId, {required bool listed}) {
      final room = client.getRoomById(roomId);
      return room != null &&
          room.isOneToOne &&
          (listed || room.oneToOnePartnerId == userId);
    }

    final listed = index._byUser[userId];
    if (listed != null && isWith(listed.$2, listed: true)) {
      return MergedContact.resolve(client, listed.$1);
    }
    for (final (contact, roomId) in index._unlisted) {
      if (isWith(roomId, listed: false)) {
        return MergedContact.resolve(client, contact);
      }
    }
    return null;
  }
}
