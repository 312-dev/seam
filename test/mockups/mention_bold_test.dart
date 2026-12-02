// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

// ignore_for_file: depend_on_referenced_packages, implementation_imports

// A mockup, for approval, of mentions drawn as bold names instead of
// chips, in real bubbles at phone width, light and dark: an outgoing
// iMessage bubble, an outgoing Google Messages bubble and an incoming one,
// each mentioning someone else, a room and the user. Three options side by
// side: 1, today's chip; 2, the name in bold in the bubble's text colour;
// 3, as 2 with the user's own name in the accent colour on incoming
// bubbles. Options 2 and 3 are drawn with the bubbles' own bold and colour
// formatting; nothing is built. To build/mention_bold/<theme>_<option>.png
// and sheet.png:
//
//   flutter test test/mockups/mention_bold_test.dart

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
const _width = 412.0;
const _height = 330.0;

/// How the three mentions in a message are written, by option.
enum _Option {
  chip('1. Chip with avatar (today)'),
  bold('2. Bold name, no chip'),
  boldYou('3. Bold; you in the accent colour');

  final String caption;
  const _Option(this.caption);
}

void main() {
  late FakeChatListClient client;
  final out = Directory('build/mention_bold');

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
    client = await setUpFakeChatList('mention bold');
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

  /// The formatted body mentioning Harrison, #lounge and the user, as
  /// [option] draws them; [accent] is the theme's, for the user's name on
  /// an incoming bubble.
  String html(_Option option, {required bool incoming, required Color accent}) {
    String bold(String text) => '<strong>$text</strong>';
    final hex =
        '#${(accent.toARGB32() & 0xFFFFFF).toRadixString(16).padLeft(6, '0')}';
    return switch (option) {
      _Option.chip =>
        '<a href="https://matrix.to/#/$_harrison">Harrison</a>, '
            '<a href="https://matrix.to/#/#lounge:x">#lounge</a> and '
            '<a href="https://matrix.to/#/${client.userID}">Gray</a>',
      _Option.bold =>
        '${bold('Harrison')}, ${bold('#lounge')} and ${bold('Gray')}',
      _Option.boldYou =>
        '${bold('Harrison')}, ${bold('#lounge')} and '
            '${incoming ? '<span data-mx-color="$hex">${bold('Gray')}</span>' : bold('Gray')}',
    };
  }

  Event message(Room room, String sender, String id, String formatted) => Event(
    content: {
      'msgtype': 'm.text',
      'body': 'Harrison, #lounge and Gray',
      'format': 'org.matrix.custom.html',
      'formatted_body': formatted,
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
      tester.view.physicalSize = const Size(_width * 2, _height * 2);
      tester.view.devicePixelRatio = 2;
      addTearDown(tester.view.reset);
      final prefs = await SharedPreferences.getInstance();
      final imessage = chat(
        '!im:x',
        bot: '@imessagebot:x',
        network: 'iMessage',
      );
      final gmessages = chat(
        '!gm:x',
        bot: '@gmessagesbot:x',
        network: 'Google Messages',
      );
      final plain = chat('!in:x');
      Color? accent;
      for (final option in _Option.values) {
        Widget app(List<Event> events) => RepaintBoundary(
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
                          option.caption,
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
        );
        if (accent == null) {
          await tester.pumpWidget(app(const []));
          await tester.pumpAndSettle();
          accent = Theme.of(
            tester.element(find.byType(Scaffold)),
          ).colorScheme.primary;
        }
        await tester.pumpWidget(
          app([
            message(
              imessage,
              client.userID!,
              r'$im',
              html(option, incoming: false, accent: accent),
            ),
            message(
              gmessages,
              client.userID!,
              r'$gm',
              html(option, incoming: false, accent: accent),
            ),
            message(
              plain,
              _harrison,
              r'$in',
              html(option, incoming: true, accent: accent),
            ),
          ]),
        );
        await tester.pumpAndSettle();
        final boundary = tester.renderObject<RenderRepaintBoundary>(
          find.byKey(const ValueKey('shot')),
        );
        await tester.runAsync(() async {
          final image = await boundary.toImage(pixelRatio: 2);
          final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
          image.dispose();
          File(
            '${out.path}/${brightness.name}_${option.name}.png',
          ).writeAsBytesSync(bytes!.buffer.asUint8List());
        });
      }
    });
  }

  test('sheet', () {
    const gap = 24;
    final rows = [
      for (final theme in ['light', 'dark'])
        [
          for (final option in _Option.values)
            img.decodePng(
              File('${out.path}/${theme}_${option.name}.png').readAsBytesSync(),
            )!,
        ],
    ];
    final width = rows.first.first.width;
    final height = rows.first.first.height;
    final sheet = img.Image(
      width: 3 * width + 4 * gap,
      height: 2 * height + 3 * gap,
    );
    img.fill(sheet, color: img.ColorRgb8(18, 18, 20));
    for (final (r, row) in rows.indexed) {
      for (final (c, panel) in row.indexed) {
        img.compositeImage(
          sheet,
          panel,
          dstX: gap + c * (width + gap),
          dstY: gap + r * (height + gap),
        );
      }
    }
    File('${out.path}/sheet.png').writeAsBytesSync(img.encodePng(sheet));
  });
}
