// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:fluffychat/config/setting_keys.dart';
import 'package:fluffychat/pages/chat/chat_app_bar_title.dart';
import 'package:fluffychat/utils/merged_contacts/person_photo.dart';
import 'package:fluffychat/widgets/avatar.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:matrix/matrix.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'fake_rooms.dart';

/// A person's address book photo comes before any network's picture
/// (merged_contact_picture_test.dart has the networks' order).
void main() {
  late Client client;

  setUp(() async => client = await fakeMergedClient());

  group('address book photos', () {
    late Directory dir;
    final photo = Uint8List.fromList(List.generate(64, (i) => i));

    setUp(() {
      dir = Directory.systemTemp.createTempSync('address_book_photos');
      AddressBookPhotos.debugDirectory = dir;
      AddressBookPhotos.debugReset();
    });

    tearDown(() {
      AddressBookPhotos.debugDirectory = null;
      AddressBookPhotos.debugReset();
      dir.deleteSync(recursive: true);
    });

    test('are found by any number or email of the person', () async {
      await AddressBookPhotos.keep({
        '+12245586820': photo,
        'sal@example.com': photo,
      });
      expect(AddressBookPhotos.photoFor(['+12245586820']), photo);
      expect(AddressBookPhotos.photoFor(['x', 'sal@example.com']), photo);
      expect(AddressBookPhotos.photoFor(['+14045550000']), isNull);
    });

    test(
      'a fresh isolate reads them from disk, not the address book',
      () async {
        await AddressBookPhotos.keep({'+12245586820': photo});
        // A notification's background isolate starts with nothing in memory.
        AddressBookPhotos.debugReset();
        expect(AddressBookPhotos.photoFor(['+12245586820']), isNull);
        expect(await AddressBookPhotos.load(['+12245586820']), photo);
        expect(await AddressBookPhotos.load(['+14045550000']), isNull);
      },
    );

    test(
      'a new read replaces them, and forgetting drops them from disk',
      () async {
        await AddressBookPhotos.keep({'+12245586820': photo, '+1555': photo});
        await AddressBookPhotos.keep({'+12245586820': photo});
        AddressBookPhotos.debugReset();
        expect(await AddressBookPhotos.load(['+1555']), isNull);
        await AddressBookPhotos.forget();
        AddressBookPhotos.debugReset();
        expect(await AddressBookPhotos.load(['+12245586820']), isNull);
        expect(dir.listSync(), isEmpty);
      },
    );

    testWidgets('come first in a chat\'s header, for the person\'s number', (
      tester,
    ) async {
      SharedPreferences.setMockInitialValues({});
      final store = await AppSettings.init(loadWebConfigFile: false);
      final room = addDirectChat(
        client,
        id: '!sal-gm:x',
        partner: '@gmessages_4.2496:x',
        name: 'Sal',
      );
      room.setState(
        StrippedStateEvent(
          type: EventTypes.RoomAvatar,
          content: {'url': 'mxc://x/gmessages-sal'},
          senderId: '@gmessagesbot:x',
          stateKey: '',
        ),
      );
      // The bridge publishes the ghost's number on its profile.
      await store.setString(
        'chat.fluffy.merged_contacts.profile.@gmessages_4.2496:x',
        jsonEncode({
          'fetched': DateTime.now().millisecondsSinceEpoch,
          'value': ['tel:+12245586820'],
        }),
      );
      Avatar header() => tester.widget<Avatar>(find.byType(Avatar));
      Future<void> show() => tester.pumpWidget(
        MaterialApp(
          home: ChatHeaderAvatar(room: room, contact: null, name: 'Sal'),
        ),
      );

      await show();
      expect(header().photo, isNull);
      expect(header().mxContent, Uri.parse('mxc://x/gmessages-sal'));

      await tester.runAsync(
        () => AddressBookPhotos.keep({'+12245586820': photo}),
      );
      await show();
      expect(header().photo, photo);
    });

    test('an entry is kept by each of its numbers and emails, normalised', () {
      expect(
        AddressBookPhotos.identifiersOfEntry(
          ['(224) 558-6820', '12'],
          ['Sal@Example.com '],
          region: 'US',
        ),
        ['+12245586820', 'sal@example.com'],
      );
    });
  });
}
