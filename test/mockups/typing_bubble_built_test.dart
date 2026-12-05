// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

// ignore_for_file: depend_on_referenced_packages

// Renders the typing bubble as built, at phone width with the real theme,
// fonts, message bubbles, TypingIndicatorRow and TypingAnimation (on its
// first frame, three dots at rest): two messages from Sam and his typing
// dots continuing his run, beside the moment a one-line message from him
// takes the dots' place, to build/typing-bubble-built/<context>.png for a
// one-to-one chat dark and light and a group dark.
//
//   flutter test test/mockups/typing_bubble_built_test.dart

import 'dart:io';
import 'dart:ui' as ui;

import 'package:fluffychat/config/themes.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pages/chat/events/message.dart';
import 'package:fluffychat/pages/chat/typing_indicators.dart';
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

const _out = 'build/typing-bubble-built';
const _seed = Color(0xFF1A5AD7);
const _cell = Size(412, 230);

class _Matrix extends FakeMatrix {
  _Matrix(super.fakeClient, super.prefs);

  @override
  bool get isMultiAccount => false;
}

enum _Context {
  oneToOneDark('one-to-one_dark', Brightness.dark, oneToOne: true),
  groupDark('group_dark', Brightness.dark, oneToOne: false),
  oneToOneLight('one-to-one_light', Brightness.light, oneToOne: true);

  final String file;
  final Brightness brightness;
  final bool oneToOne;

  const _Context(this.file, this.brightness, {required this.oneToOne});
}

void main() {
  late FakeChatListClient client;
  var run = 0;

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
  });

  setUp(() async {
    client = await setUpFakeChatList('typing bubble built');
    run++;
  });

  tearDown(() => tearDownFakeChatList(client));

  for (final scene in _Context.values) {
    testWidgets(scene.file, (tester) async {
      const dpr = 2.0;
      tester.view.physicalSize = const Size(2 * 412 + 3 * 24, 600) * dpr;
      tester.view.devicePixelRatio = dpr;
      addTearDown(tester.view.reset);
      final room = scene.oneToOne
          ? addFakeChat(client, '!dm$run:x', 'Sam', partner: '@sam:x')
          : addFakeChat(client, '!grp$run:x', 'Squad Goals');
      for (final (user, name) in [('@sam:x', 'Sam'), ('@me:x', 'Me')]) {
        room.setState(
          StrippedStateEvent(
            type: EventTypes.RoomMember,
            content: {'membership': 'join', 'displayname': name},
            senderId: user,
            stateKey: user,
          ),
        );
      }
      room.ephemerals['m.typing'] = BasicEvent(
        type: 'm.typing',
        content: {
          'user_ids': ['@sam:x'],
        },
      );
      final start = DateTime(2026, 12, 2, 19, 30);
      var minute = 0;
      Event message(String id, String body) => Event(
        content: {'msgtype': MessageTypes.Text, 'body': body},
        type: EventTypes.Message,
        eventId: id,
        senderId: '@sam:x',
        originServerTs: start.add(Duration(minutes: minute++)),
        room: room,
      );
      final first = message(r'$first', 'Are you still coming?');
      final second = message(r'$second', 'I can bring the speaker');
      final arrived = message(r'$arrived', 'On my way');
      final timeline = Timeline(
        room: room,
        chunk: TimelineChunk(events: [arrived, second, first]),
      );
      final prefs = await SharedPreferences.getInstance();

      Widget messageOf(Event event, {Event? next, Event? previous}) => Message(
        event,
        nextEvent: next,
        previousEvent: previous,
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
        timeline: timeline,
      );

      Widget chat(List<Widget> rows, ThemeData theme) => SizedBox.fromSize(
        size: _cell,
        child: ColoredBox(
          color: theme.colorScheme.surface,
          child: Column(
            mainAxisAlignment: MainAxisAlignment.end,
            children: [...rows, const SizedBox(height: 20)],
          ),
        ),
      );

      const labelStyle = TextStyle(
        fontFamily: 'GoogleSansFlex',
        color: Color(0xFFE6E1E5),
        fontSize: 15,
        height: 1.35,
      );
      final height = TypingIndicatorRow.bubbleHeight;
      final shot = GlobalKey();
      await tester.pumpWidget(
        Provider<MatrixState>.value(
          value: _Matrix(client, prefs),
          child: MaterialApp(
            debugShowCheckedModeBanner: false,
            localizationsDelegates: L10n.localizationsDelegates,
            supportedLocales: L10n.supportedLocales,
            home: Builder(
              builder: (context) => Theme(
                data: FluffyThemes.buildTheme(context, scene.brightness, _seed),
                child: Builder(
                  builder: (context) {
                    final theme = Theme.of(context);
                    Widget column(String label, Widget frame) => SizedBox(
                      width: _cell.width,
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          SizedBox(
                            height: 44,
                            child: Text(label, style: labelStyle),
                          ),
                          frame,
                        ],
                      ),
                    );
                    return Align(
                      alignment: Alignment.topLeft,
                      child: RepaintBoundary(
                        key: shot,
                        child: Material(
                          color: const Color(0xFF34343A),
                          child: Padding(
                            padding: const EdgeInsets.all(24),
                            child: Row(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                column(
                                  'Sam is typing: a round bubble '
                                  '${height.toStringAsFixed(0)}dp tall',
                                  chat([
                                    messageOf(first, previous: second),
                                    messageOf(second, next: first),
                                    TypingIndicatorRow(
                                      rooms: [room],
                                      oneToOne: scene.oneToOne,
                                      newestFromOwn: false,
                                      newestSenderId: second.senderId,
                                    ),
                                  ], theme),
                                ),
                                const SizedBox(width: 24),
                                column(
                                  '"On my way" arrives in the dots\' place',
                                  chat([
                                    messageOf(first, previous: second),
                                    messageOf(
                                      second,
                                      next: first,
                                      previous: arrived,
                                    ),
                                    messageOf(arrived, next: second),
                                  ], theme),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    );
                  },
                ),
              ),
            ),
          ),
        ),
      );
      // Real time for the app's localizations and the bubbles' senders,
      // and under the dots' first 300ms of fake time, so they stay at rest.
      for (var i = 0; i < 5; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 50)),
        );
        await tester.pump(const Duration(milliseconds: 50));
      }

      final boundary =
          shot.currentContext!.findRenderObject()! as RenderRepaintBoundary;
      await tester.runAsync(() async {
        final image = await boundary.toImage(pixelRatio: dpr);
        final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
        image.dispose();
        File('$_out/${scene.file}.png')
          ..createSync(recursive: true)
          ..writeAsBytesSync(bytes!.buffer.asUint8List());
      });
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 1));
    });
  }
}
