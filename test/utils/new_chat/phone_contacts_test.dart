// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:fluffychat/config/setting_keys.dart';
import 'package:fluffychat/utils/new_chat/phone_contacts.dart';
import 'package:fluffychat/utils/platform_infos.dart';
import 'package:flutter/services.dart';
import 'package:flutter_contacts/flutter_contacts.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Answers the flutter_contacts channel as the platform would: [status] for
/// a check, [afterRequest] once a request was made, and [contacts] for a
/// read. Records the methods called.
class _FakeContacts {
  String status;
  String afterRequest;
  List<Contact> contacts;
  final List<String> calls = [];

  _FakeContacts({
    required this.status,
    String? afterRequest,
    this.contacts = const [],
  }) : afterRequest = afterRequest ?? status;

  Future<Object?> handle(MethodCall call) async {
    calls.add(call.method);
    switch (call.method) {
      case 'permissions.check':
        return status;
      case 'permissions.request':
        status = afterRequest;
        return status;
      case 'crud.getAll':
        return [for (final contact in contacts) contact.toJson()];
    }
    return null;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('flutter_contacts');
  late _FakeContacts fake;

  void install(_FakeContacts contacts) {
    fake = contacts;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, fake.handle);
  }

  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    await AppSettings.init(loadWebConfigFile: false);
  });

  setUp(() async {
    await AppSettings.store.remove(AppSettings.phoneContactsDeclined.key);
  });

  tearDown(() {
    PlatformInfos.debugOperatingSystem = null;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
  });

  group('on iOS', () {
    setUp(() => PlatformInfos.debugOperatingSystem = 'ios');

    test('offers the address book before the user was ever asked', () async {
      install(_FakeContacts(status: 'notDetermined'));
      expect(PhoneContacts.isSupported, isTrue);
      expect(await PhoneContacts.shouldOffer(), isTrue);
    });

    test('does not offer once the system says no, as it will not ask '
        'again', () async {
      install(_FakeContacts(status: 'permanentlyDenied'));
      expect(await PhoneContacts.shouldOffer(), isFalse);
      install(_FakeContacts(status: 'restricted'));
      expect(await PhoneContacts.shouldOffer(), isFalse);
    });

    test(
      'does not offer when access is already given, in full or limited',
      () async {
        install(_FakeContacts(status: 'granted'));
        expect(await PhoneContacts.shouldOffer(), isFalse);
        install(_FakeContacts(status: 'limited'));
        expect(await PhoneContacts.shouldOffer(), isFalse);
      },
    );

    test('a refusal at the prompt is remembered and the offer goes', () async {
      install(
        _FakeContacts(
          status: 'notDetermined',
          afterRequest: 'permanentlyDenied',
        ),
      );
      expect(await PhoneContacts.request(), isFalse);
      expect(AppSettings.phoneContactsDeclined.value, isTrue);
      expect(await PhoneContacts.shouldOffer(), isFalse);
    });

    test('limited access reads the contacts the user shared', () async {
      install(
        _FakeContacts(
          status: 'notDetermined',
          afterRequest: 'limited',
          contacts: [
            Contact(
              displayName: 'Kate Bell',
              phones: [Phone(number: '(555) 564-8583')],
            ),
            Contact(displayName: 'No number'),
          ],
        ),
      );
      expect(await PhoneContacts.request(), isTrue);
      expect(AppSettings.phoneContactsDeclined.value, isFalse);
      final entries = await PhoneContacts.load();
      expect(entries.map((entry) => entry.name), ['Kate Bell']);
      expect(entries.single.phones, ['(555) 564-8583']);
    });
  });

  group('on Android', () {
    setUp(() => PlatformInfos.debugOperatingSystem = 'android');

    test('offers while the permission is denied, as Android may ask '
        'again', () async {
      install(_FakeContacts(status: 'denied'));
      expect(await PhoneContacts.shouldOffer(), isTrue);
    });
  });

  group('on macOS and Windows', () {
    test('there is no offer and no call to the plugin', () async {
      for (final os in ['macos', 'windows']) {
        PlatformInfos.debugOperatingSystem = os;
        install(_FakeContacts(status: 'notDetermined'));
        expect(PhoneContacts.isSupported, isFalse);
        expect(await PhoneContacts.shouldOffer(), isFalse);
        expect(fake.calls, isEmpty);
      }
    });
  });
}
