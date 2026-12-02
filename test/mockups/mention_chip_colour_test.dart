// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

// ignore_for_file: depend_on_referenced_packages, implementation_imports

// Renders mention chips in real bubbles at phone width, light and dark: an
// outgoing iMessage bubble, an outgoing Google Messages bubble and an
// incoming one, each mentioning someone else, a room and the user. To
// build/mention_chip_colour/<theme>.png:
//
//   flutter test test/mockups/mention_chip_colour_test.dart

import 'dart:io';
import 'dart:ui' as ui;

import 'package:fluffychat/config/themes.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pages/chat/events/message.dart';
import 'package:fluffychat/utils/merged_contacts/network_colors.dart';
import 'package:fluffychat/widgets/matrix.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:matrix/matrix.dart';
import 'package:matrix/src/models/timeline_chunk.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../pages/chat_list/chat_list_fakes.dart';

const _harrison = '@imessage_harrison:x';

void main() {
  late FakeChatListClient client;

  setUpAll(() async {
    final loader = FontLoader('GoogleSansFlex');
    for (final weight in ['Regular', 'Medium']) {
      final file = File(
        'assets/fonts/google_sans_flex/GoogleSansFlex-$weight.ttf',
      );
      loader.addFont(
        Future.value(ByteData.sublistView(file.readAsBytesSync())),
      );
    }
    await loader.load();
  });

  setUp(() async {
    client = await setUpFakeChatList('mention chip colour');
  });

  tearDown(() => tearDownFakeChatList(client));

  Room chat(String id, {String? bot, String? network}) {
    final room = addFakeChat(client, id, 'Squad Goals');
    if (bot != null) addFakeBridge(room, bot: bot, network: network!);
    for (final (user, name) in [
      (_harrison, 'Harrison Young'),
      (client.userID!, 'Gray'),
    ]) {
      room.setState(
        StrippedStateEvent(
          type: EventTypes.RoomMember,
          content: {'membership': 'join', 'displayname': name},
          senderId: user,
          stateKey: user,
        ),
      );
    }
    return room;
  }

  Event mention(Room room, String sender, String id) => Event(
    content: {
      'msgtype': 'm.text',
      'body': 'Harrison, #lounge and Gray',
      'format': 'org.matrix.custom.html',
      'formatted_body':
          '<a href="https://matrix.to/#/$_harrison">Harrison</a>, '
          '<a href="https://matrix.to/#/#lounge:x">#lounge</a> and '
          '<a href="https://matrix.to/#/${client.userID}">Gray</a>',
    },
    type: EventTypes.Message,
    eventId: id,
    senderId: sender,
    originServerTs: DateTime(2026, 12, 1, 10),
    status: EventStatus.synced,
    room: room,
  );

  for (final brightness in Brightness.values) {
    testWidgets(brightness.name, (tester) async {
      tester.view.physicalSize = const Size(412 * 2, 420 * 2);
      tester.view.devicePixelRatio = 2;
      addTearDown(tester.view.reset);
      final events = [
        mention(
          chat('!im:x', bot: '@imessagebot:x', network: 'iMessage'),
          client.userID!,
          r'$im',
        ),
        mention(
          chat('!gm:x', bot: '@gmessagesbot:x', network: 'Google Messages'),
          client.userID!,
          r'$gm',
        ),
        mention(chat('!in:x'), _harrison, r'$in'),
      ];
      final prefs = await SharedPreferences.getInstance();
      await tester.pumpWidget(
        RepaintBoundary(
          key: const ValueKey('shot'),
          child: Provider<MatrixState>.value(
            value: FakeMatrix(client, prefs),
            child: MaterialApp(
              debugShowCheckedModeBanner: false,
              localizationsDelegates: L10n.localizationsDelegates,
              supportedLocales: L10n.supportedLocales,
              builder: (context, child) => Theme(
                data: FluffyThemes.buildTheme(context, brightness),
                child: child!,
              ),
              home: Scaffold(
                body: ListView(
                  padding: const EdgeInsets.symmetric(vertical: 16),
                  children: [
                    for (final event in events)
                      Message(
                        event,
                        bigEmojis: const {},
                        onSelect: (_) {},
                        onInfoTab: (_) {},
                        scrollToEventId: (_) {},
                        onSwipe: () {},
                        onMention: () {},
                        onEdit: () {},
                        enterThread: null,
                        singleSelected: false,
                        hideReactionPicker: true,
                        // As the chat page colours the user's bubbles.
                        networkColor: NetworkColors.bubbleColorOf(event.room),
                        timeline: Timeline(
                          room: event.room,
                          chunk: TimelineChunk(events: [event]),
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final boundary = tester.renderObject<RenderRepaintBoundary>(
        find.byKey(const ValueKey('shot')),
      );
      await tester.runAsync(() async {
        final image = await boundary.toImage(pixelRatio: 2);
        final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
        image.dispose();
        final out = Directory('build/mention_chip_colour')
          ..createSync(recursive: true);
        File(
          '${out.path}/${brightness.name}.png',
        ).writeAsBytesSync(bytes!.buffer.asUint8List());
      });
    });
  }
}
