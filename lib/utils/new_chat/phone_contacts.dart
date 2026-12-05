// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:typed_data';

import 'package:fluffychat/config/setting_keys.dart';
import 'package:fluffychat/utils/merged_contacts/person_photo.dart';
import 'package:fluffychat/utils/merged_contacts/suggestion_service.dart';
import 'package:fluffychat/utils/new_chat/new_chat_people.dart';
import 'package:fluffychat/utils/platform_infos.dart';
import 'package:flutter_contacts/flutter_contacts.dart';
import 'package:matrix/matrix.dart';

/// The phone's address book for New Chat, on Android and iPhone.
///
/// The entries stay on the device: New Chat only sends a number or email on
/// to the user's own bridges, and only for a person the user picks. The
/// entries' photos, as thumbnails, are kept in the app's own storage
/// ([AddressBookPhotos]) to show as those people's pictures, first of all
/// (see `person_photo.dart`), in the app and its notifications.
///
/// iOS 18 and later can give access to only the contacts the user picks
/// ([PermissionStatus.limited]); that counts as allowed, and reading the
/// address book then returns those contacts.
class PhoneContacts {
  PhoneContacts._();

  /// Whether this platform has an address book New Chat reads.
  static bool get isSupported => PlatformInfos.isAndroid || PlatformInfos.isIOS;

  /// Whether New Chat offers to read the address book: supported, not yet
  /// allowed, the user has not said no, and the system can still ask.
  ///
  /// iOS asks once: after a refusal there, or with access switched off in
  /// Settings or by a policy, the plugin reports
  /// [PermissionStatus.permanentlyDenied] or [PermissionStatus.restricted]
  /// and a request shows nothing, so there is no offer. Android's check
  /// reports only granted or denied, and asks again after one refusal.
  static Future<bool> shouldOffer() async {
    if (!isSupported || AppSettings.phoneContactsDeclined.value) return false;
    final PermissionStatus status;
    try {
      status = await FlutterContacts.permissions.check(PermissionType.read);
    } catch (e, s) {
      Logs().w('Unable to check the contacts permission', e, s);
      return true;
    }
    return switch (status) {
      PermissionStatus.granted ||
      PermissionStatus.limited ||
      PermissionStatus.permanentlyDenied ||
      PermissionStatus.restricted => false,
      PermissionStatus.denied || PermissionStatus.notDetermined => true,
    };
  }

  static Future<bool> isAllowed() async {
    if (!isSupported) return false;
    try {
      return await FlutterContacts.permissions.has(PermissionType.read);
    } catch (e, s) {
      Logs().w('Unable to check the contacts permission', e, s);
      return false;
    }
  }

  /// Asks for the contacts permission. A refusal is remembered so New Chat
  /// does not offer again.
  static Future<bool> request() async {
    if (!isSupported) return false;
    PermissionStatus status;
    try {
      status = await FlutterContacts.permissions.request(PermissionType.read);
    } catch (e, s) {
      Logs().w('Unable to request the contacts permission', e, s);
      status = PermissionStatus.denied;
    }
    final granted =
        status == PermissionStatus.granted ||
        status == PermissionStatus.limited;
    if (!granted) await decline();
    return granted;
  }

  /// Remembers that the user does not want the address book in New Chat,
  /// and drops its photos.
  static Future<void> decline() async {
    await AppSettings.phoneContactsDeclined.setItem(true);
    await _keepPhotos(const {});
  }

  /// Shows the photos kept from the address book at once, then reads the
  /// address book again for new ones, when allowed: at the app's start, so
  /// notifications and the chat list have them before New Chat opens.
  static Future<void> refreshPhotos() async {
    if (!isSupported) return;
    await AddressBookPhotos.warmUp();
    await load();
  }

  static Future<void> _keepPhotos(Map<String, Uint8List> photos) async {
    if (!isSupported) return;
    try {
      await AddressBookPhotos.keep(photos);
    } catch (e, s) {
      Logs().w('Unable to keep the address book photos', e, s);
    }
  }

  /// The address book's people with a number or email, read afresh on each
  /// call, so a contact added while Seam runs (its process lives for days on
  /// Android) is there the next time New Chat opens. Empty when not
  /// allowed. The plugin reads off the UI thread on Android and iOS. Their
  /// photos' thumbnails are kept as they are read ([AddressBookPhotos]), and
  /// dropped once access is gone.
  static Future<List<PhoneBookEntry>> load() async {
    if (!await isAllowed()) {
      await _keepPhotos(const {});
      return const [];
    }
    try {
      final contacts = await FlutterContacts.getAll(
        properties: {
          ContactProperty.phone,
          ContactProperty.email,
          ContactProperty.photoThumbnail,
        },
      );
      final region = MergeSuggestionService.defaultPhoneRegion();
      final photos = <String, Uint8List>{
        for (final contact in contacts)
          if (contact.photo?.thumbnail case final thumbnail?
              when thumbnail.isNotEmpty)
            for (final identifier in AddressBookPhotos.identifiersOfEntry(
              [
                for (final phone in contact.phones)
                  phone.normalizedNumber ?? phone.number,
              ],
              [for (final email in contact.emails) email.address],
              region: region,
            ))
              identifier: thumbnail,
      };
      await _keepPhotos(photos);
      return [
        for (final contact in contacts)
          if (contact.phones.isNotEmpty || contact.emails.isNotEmpty)
            PhoneBookEntry(
              name: contact.displayName ?? '',
              phones: [
                for (final phone in contact.phones)
                  phone.normalizedNumber ?? phone.number,
              ],
              emails: [for (final email in contact.emails) email.address],
            ),
      ];
    } catch (e, s) {
      Logs().w('Unable to read the phone contacts', e, s);
      return const [];
    }
  }
}
