// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

// ignore_for_file: depend_on_referenced_packages, implementation_imports

// Renders mentions as built, bold names, in real bubbles at phone width,
// light and dark: an outgoing iMessage bubble, an outgoing Google Messages
// bubble and an incoming one, each mentioning someone else, a room and the
// user, as mention links. To build/mention_bold_built/<theme>.png, and
// beside the approved mockup's panel (build/mention_bold_built/
// mockup_<theme>.png, copied in from the mockup's render) to
// <theme>_side_by_side.png:
//
//   flutter test test/mockups/mention_bold_built_test.dart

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
import 'package:image/image.dart' as img;
import 'package:material_ui/material_ui.dart';
import 'package:matrix/matrix.dart';
import 'package:matrix/src/models/timeline_chunk.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../pages/chat_list/chat_list_fakes.dart';

const _harrison = '@imessage_harrison:x';

void main() {
  late FakeChatListClient client;
  final out = Directory('build/mention_bold_built');

  setUpAll(() async {
    final loader = FontLoader('GoogleSansFlex');
    for (final weight in ['Regular', 'Medium', 'SemiBold', 'Bold']) {
      final file = File(
        'assets/fonts/google_sans_flex/GoogleSansFlex-$weight.ttf',
      );
      loader.addFont(
        Future.value(ByteData.sublistView(file.readAsBytesSync())),
      );
    }
    await loader.load();
    out.createSync(recursive: true);
  });

  setUp(() async {
    client = await setUpFakeChatList('mention bold built');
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
      tester.view.physicalSize = const Size(412 * 2, 330 * 2);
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
              home: Builder(
                builder: (context) => Scaffold(
                  body: ListView(
                    padding: const EdgeInsets.only(bottom: 12),
                    children: [
                      Container(
                        color: Theme.of(context).colorScheme.surfaceContainer,
                        padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
                        child: Text(
                          'Built: bold names, you in the accent colour',
                          style: Theme.of(context).textTheme.titleSmall,
                        ),
                      ),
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
        final built = bytes!.buffer.asUint8List();
        File('${out.path}/${brightness.name}.png').writeAsBytesSync(built);
        final mockupFile = File('${out.path}/mockup_${brightness.name}.png');
        if (!mockupFile.existsSync()) return;
        // The approved mockup on the left, as built on the right.
        final mockup = img.decodePng(mockupFile.readAsBytesSync())!;
        final shot = img.decodePng(built)!;
        const gap = 24;
        final sheet = img.Image(
          width: mockup.width + shot.width + 3 * gap,
          height:
              (mockup.height > shot.height ? mockup.height : shot.height) +
              2 * gap,
        );
        img.fill(sheet, color: img.ColorRgb8(18, 18, 20));
        img.compositeImage(sheet, mockup, dstX: gap, dstY: gap);
        img.compositeImage(
          sheet,
          shot,
          dstX: 2 * gap + mockup.width,
          dstY: gap,
        );
        File(
          '${out.path}/${brightness.name}_side_by_side.png',
        ).writeAsBytesSync(img.encodePng(sheet));
      });
    });
  }
}
