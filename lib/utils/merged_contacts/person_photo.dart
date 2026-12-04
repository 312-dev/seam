// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

/// Whose picture shows for a person, one rule wherever Seam shows one (New
/// Chat, the chat list, a chat's header and details, notifications):
///
/// 1. their photo in the phone's address book ([AddressBookPhotos]);
/// 2. else the picture of the network the user last talked with them on
///    that has one, then the networks before it, newest first
///    ([networkPictureOf]);
/// 3. else their initials, which the caller draws.
library;

import 'dart:convert';
import 'dart:io';

import 'package:fluffychat/utils/merged_contacts/merged_contact.dart';
import 'package:fluffychat/utils/merged_contacts/phone_number.dart';
import 'package:fluffychat/utils/merged_contacts/suggestion_service.dart';
import 'package:fluffychat/utils/room_kind.dart';
import 'package:flutter/foundation.dart';
import 'package:matrix/matrix.dart';
import 'package:path_provider/path_provider.dart';

/// The picture of the network the user last talked with someone on that
/// has one: [rooms] (their chats, one per network) newest activity first,
/// in either direction, the first with a picture ([RoomKind.chatAvatar]).
/// Null when none has one.
Uri? networkPictureOf(Iterable<Room> rooms) {
  final newestFirst = [...rooms]
    ..sort(
      (a, b) => b.latestEventReceivedTime.compareTo(a.latestEventReceivedTime),
    );
  for (final room in newestFirst) {
    final picture = room.chatAvatar;
    if (picture != null) return picture;
  }
  return null;
}

/// The network picture of [room]'s person ([networkPictureOf]): across
/// every chat of the merged contact [room] belongs to, else [room]'s own.
Uri? networkPictureOfRoom(Room room) {
  final contact = MergedContact.ofRoom(room.client, room.id);
  return contact == null ? room.chatAvatar : networkPictureOf(contact.rooms);
}

/// Every phone number and email of the person [rooms] (a one-to-one chat,
/// or the chats of a merged contact) are with, normalised as the address
/// book's photos are kept by ([AddressBookPhotos]): the contact's stored
/// identifier and what each chat's other person is known by. Empty for
/// group chats.
Set<String> personIdentifiersOf(Client client, Iterable<Room> rooms) {
  final suggestions = MergeSuggestionService.reader(client);
  return {
    for (final room in rooms)
      if (room.isOneToOne)
        for (final identifier in suggestions.identifiersOf(room))
          identifier.value,
  };
}

/// The address book photo of [room]'s person, from memory, as the screens
/// draw it: of the merged contact [room] belongs to, else of [room]'s other
/// person. Null for a group chat, and when none is kept.
Uint8List? addressBookPhotoOfRoom(Room room) {
  if (!AddressBookPhotos.hasPhotos) return null;
  final contact = MergedContact.ofRoom(room.client, room.id);
  if (contact == null ? !room.isOneToOne : contact.isGroup) return null;
  return AddressBookPhotos.photoFor(personIdentifiersOfRoom(room));
}

/// The picture of [room]'s person for a notification, by the same rule:
/// the address book photo (read from the app's storage, never from the
/// address book itself, see [AddressBookPhotos.load]), else the network
/// picture ([networkPictureOfRoom]) as [download] fetches it. A group chat
/// has no person: its own picture, as [download] fetches it.
Future<Uint8List?> personPictureBytes(
  Room room,
  Future<Uint8List?> Function(Uri? uri) download,
) async {
  final contact = MergedContact.ofRoom(room.client, room.id);
  final person = contact == null ? room.isOneToOne : !contact.isGroup;
  if (person) {
    final photo = await AddressBookPhotos.load(personIdentifiersOfRoom(room));
    if (photo != null) return photo;
  }
  return download(
    contact == null ? room.chatAvatar : networkPictureOf(contact.rooms),
  );
}

/// [personIdentifiersOf] the person of [room], with the merged contact's
/// stored identifier and every one of its chats.
Set<String> personIdentifiersOfRoom(Room room) {
  final client = room.client;
  final contact = MergedContact.ofRoom(client, room.id);
  final stored = contact?.entry.identifier?['value'];
  return {
    ...personIdentifiersOf(client, contact?.rooms ?? [room]),
    if (stored is String) stored,
  };
}

/// The phone's address book photos, as small thumbnails, by each phone
/// number (E.164) and email (lower case) of the person they belong to.
///
/// They stay on the device: [keep] writes them to the app's own support
/// directory, where a notification shown from a background isolate reads
/// them ([load]) without asking the address book, and memory holds those
/// read for the app's screens ([photoFor]). Read with the same permission
/// as the address book's numbers (see `PhoneContacts`); [forget] drops them
/// all when that permission is gone or the user declines it.
abstract final class AddressBookPhotos {
  static final Map<String, Uint8List> _memory = {};

  /// Every identifier [keep] last saved a photo under, so one saved on disk
  /// is not looked for in vain.
  static Set<String>? _kept;

  /// Where the thumbnails are kept, for tests.
  @visibleForTesting
  static Directory? debugDirectory;

  /// Called when the kept photos change, so screens draw them.
  static final ValueNotifier<int> revision = ValueNotifier(0);

  /// Whether any photo is in memory, so a screen with none to show skips
  /// working out whose it would be.
  static bool get hasPhotos => _memory.isNotEmpty;

  static Future<Directory> _directory() async {
    final dir =
        debugDirectory ??
        Directory(
          '${(await getApplicationSupportDirectory()).path}/'
          'address_book_photos',
        );
    if (!dir.existsSync()) dir.createSync(recursive: true);
    return dir;
  }

  static String _fileName(String identifier) =>
      base64Url.encode(utf8.encode(identifier));

  /// Keeps [photos] (thumbnail bytes by each identifier of their entry),
  /// replacing every photo kept before.
  static Future<void> keep(Map<String, Uint8List> photos) async {
    final dir = await _directory();
    final names = {for (final identifier in photos.keys) _fileName(identifier)};
    for (final file in dir.listSync().whereType<File>()) {
      final name = file.uri.pathSegments.last;
      if (!names.contains(name)) file.deleteSync();
    }
    for (final MapEntry(key: identifier, value: bytes) in photos.entries) {
      final file = File('${dir.path}/${_fileName(identifier)}');
      // Most reads find the same photos: leave those files be.
      if (file.existsSync() && file.lengthSync() == bytes.length) continue;
      file.writeAsBytesSync(bytes);
    }
    _memory
      ..clear()
      ..addAll(photos);
    _kept = photos.keys.toSet();
    revision.value++;
  }

  /// Drops every kept photo.
  static Future<void> forget() => keep(const {});

  /// The photo kept for any of [identifiers], from memory only: what the
  /// screens draw while they build. Null when none is kept, or none was
  /// read into memory yet (see [load]).
  static Uint8List? photoFor(Iterable<String> identifiers) {
    for (final identifier in identifiers) {
      final photo = _memory[identifier];
      if (photo != null) return photo;
    }
    return null;
  }

  /// The photo kept for any of [identifiers], from memory, else from disk,
  /// as a notification in a background isolate reads it.
  static Future<Uint8List?> load(Iterable<String> identifiers) async {
    final known = photoFor(identifiers);
    if (known != null) return known;
    final kept = _kept;
    final Directory dir;
    try {
      dir = await _directory();
    } catch (e) {
      Logs().w('Unable to open the address book photos', e);
      return null;
    }
    for (final identifier in identifiers) {
      if (kept != null && !kept.contains(identifier)) continue;
      final file = File('${dir.path}/${_fileName(identifier)}');
      if (!file.existsSync()) continue;
      final bytes = file.readAsBytesSync();
      return _memory[identifier] = bytes;
    }
    return null;
  }

  /// Reads every kept photo into memory, for the screens: once at start,
  /// before the address book itself is read again.
  static Future<void> warmUp() async {
    final Directory dir;
    try {
      dir = await _directory();
    } catch (e) {
      Logs().w('Unable to open the address book photos', e);
      return;
    }
    for (final file in dir.listSync().whereType<File>()) {
      try {
        final identifier = utf8.decode(
          base64Url.decode(file.uri.pathSegments.last),
        );
        _memory[identifier] ??= file.readAsBytesSync();
      } catch (_) {
        continue;
      }
    }
    revision.value++;
  }

  /// The identifiers a photo of an address book entry with [phones] and
  /// [emails] is kept by: each number as [normalizePhone] gives it in
  /// [region], each email in lower case.
  static List<String> identifiersOfEntry(
    List<String> phones,
    List<String> emails, {
    required String region,
  }) => [
    for (final phone in phones) ?normalizePhone(phone, defaultRegion: region),
    for (final email in emails)
      if (email.trim().isNotEmpty) email.trim().toLowerCase(),
  ];

  @visibleForTesting
  static void debugReset() {
    _memory.clear();
    _kept = null;
  }
}
