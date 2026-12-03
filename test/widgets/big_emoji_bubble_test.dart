// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

// ignore_for_file: implementation_imports, depend_on_referenced_packages

import 'package:emoji_picker_flutter/emoji_picker_flutter.dart';
import 'package:fluffychat/config/setting_keys.dart';
import 'package:fluffychat/config/themes.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pages/chat/events/message.dart';
import 'package:fluffychat/widgets/matrix.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:matrix/matrix.dart';
import 'package:matrix/src/models/timeline_chunk.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../utils/message_search/search_test_client.dart';
import 'render_pixels.dart';

/// Stands in for the app's Matrix widget, which widgets only ask for its
/// client.
class _FakeMatrix extends MatrixState {
  final Client fakeClient;

  _FakeMatrix(this.fakeClient);

  @override
  Client get client => fakeClient;
}

/// A message that is one emoji shows it big with no bubble around it, as a
/// photo does. Any other text, two emoji among it, keeps its bubble, as
/// does a big emoji that quotes the message it replies to.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Client client;
  late Room room;
  const green = Color(0xFF34C759);

  // Every emoji the picker offers, as the chat page collects them.
  final bigEmojis = {
    for (final category in defaultEmojiSet)
      for (final emoji in category.emoji) emoji.emoji,
  };

  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    await AppSettings.init(loadWebConfigFile: false);
    client = await createSearchTestClient();
    room = client.rooms.firstWhere((room) => !room.isSpace);
  });

  Event textEvent(String body, {required bool own}) => Event(
    content: {'msgtype': 'm.text', 'body': body},
    type: EventTypes.Message,
    eventId: '\$${own ? 'own' : 'other'}-${body.hashCode}',
    senderId: own ? client.userID! : '@alice:example.org',
    originServerTs: DateTime(2026, 12, 2, 10, 58),
    room: room,
  );

  /// Shows [event] in a chat with [others] older than it, its own bubble in
  /// [networkColor] when given, and returns the messages whose menu a long
  /// press opened.
  Future<List<Event>> pumpMessage(
    WidgetTester tester,
    Event event, {
    Brightness brightness = Brightness.light,
    Color? networkColor,
    List<Event> others = const [],
  }) async {
    final timeline = Timeline(
      room: room,
      chunk: TimelineChunk(events: [event, ...others]),
    );
    final opened = <Event>[];
    await tester.pumpWidget(
      Provider<MatrixState>.value(
        value: _FakeMatrix(client),
        child: MaterialApp(
          theme: ThemeData(brightness: brightness),
          localizationsDelegates: L10n.localizationsDelegates,
          supportedLocales: L10n.supportedLocales,
          home: Scaffold(
            body: ListView(
              children: [
                Message(
                  event,
                  bigEmojis: bigEmojis,
                  onSelect: (_) {},
                  onContextMenu: (event, _, {byKeyboard = false}) =>
                      opened.add(event),
                  onInfoTab: (_) {},
                  scrollToEventId: (_) {},
                  onSwipe: () {},
                  onMention: () {},
                  onEdit: () {},
                  enterThread: null,
                  singleSelected: false,
                  hideReactionPicker: true,
                  timeline: timeline,
                  networkColor: networkColor,
                ),
              ],
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    return opened;
  }

  /// The colours along the edges of the bubble holding [body].
  Future<Set<Color>> edgeColors(WidgetTester tester, String body) async {
    final colors = await bubbleEdgeColors(
      tester,
      find.text(body, findRichText: true),
    );
    expect(colors, isNotEmpty);
    // Reading the pixels runs real time, in which the bubble may ask for
    // its sender; let that request's timer run out.
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(minutes: 1));
    return colors.toSet();
  }

  /// Nothing painted: the chat's background shows through.
  final bare = {const Color(0x00000000)};

  for (final brightness in Brightness.values) {
    group(brightness.name, () {
      for (final (who, own, network) in [
        ('own', true, null),
        ('incoming', false, null),
        ('own bridged', true, green),
      ]) {
        testWidgets('a $who message of one emoji has no bubble', (
          tester,
        ) async {
          await pumpMessage(
            tester,
            textEvent('😂', own: own),
            brightness: brightness,
            networkColor: network,
          );
          expect(await edgeColors(tester, '😂'), bare);
        });

        for (final body in ['Same here', '😂😂']) {
          testWidgets('a $who message "$body" keeps its bubble', (
            tester,
          ) async {
            await pumpMessage(
              tester,
              textEvent(body, own: own),
              brightness: brightness,
              networkColor: network,
            );
            final theme = Theme.of(tester.element(find.byType(Message)));
            final bubble = own
                ? network ?? theme.bubbleColor
                : theme.colorScheme.surfaceContainerHigh;
            expect(await edgeColors(tester, body), {bubble});
          });
        }
      }
    });
  }

  testWidgets('a big emoji that replies keeps its bubble, as the quote is '
      'coloured for it', (tester) async {
    final question = textEvent('Did you see the final score?', own: false);
    await pumpMessage(
      tester,
      Event(
        content: {
          'msgtype': 'm.text',
          'body': '😂',
          'm.relates_to': {
            'm.in_reply_to': {'event_id': question.eventId},
          },
        },
        type: EventTypes.Message,
        eventId: r'$reply',
        senderId: client.userID!,
        originServerTs: DateTime(2026, 12, 2, 10, 59),
        room: room,
      ),
      others: [question],
    );
    final theme = Theme.of(tester.element(find.byType(Message)));
    expect(await edgeColors(tester, '😂'), {theme.bubbleColor});
  });

  testWidgets('a single emoji in a formatted message keeps its bubble', (
    tester,
  ) async {
    await pumpMessage(
      tester,
      Event(
        content: {
          'msgtype': 'm.text',
          'body': '😂',
          'format': 'org.matrix.custom.html',
          'formatted_body': '<b>😂</b>',
        },
        type: EventTypes.Message,
        eventId: r'$formatted',
        senderId: client.userID!,
        originServerTs: DateTime(2026, 12, 2, 10, 58),
        room: room,
      ),
    );
    final theme = Theme.of(tester.element(find.byType(Message)));
    expect(await edgeColors(tester, '😂'), {theme.bubbleColor});
  });

  /// The colour [span] draws [char] in, [inherited] being the style of the
  /// spans above it.
  Color? colorOf(InlineSpan span, String char, [TextStyle? inherited]) {
    if (span is! TextSpan) return null;
    final style = inherited?.merge(span.style) ?? span.style;
    if (span.text?.contains(char) ?? false) return style?.color;
    for (final child in span.children ?? const <InlineSpan>[]) {
      final color = colorOf(child, char, style);
      if (color != null) return color;
    }
    return null;
  }

  for (final brightness in Brightness.values) {
    testWidgets('an own emote of one emoji keeps its "*" readable with no '
        'bubble behind it, ${brightness.name}', (tester) async {
      await pumpMessage(
        tester,
        Event(
          content: {'msgtype': MessageTypes.Emote, 'body': '😂'},
          type: EventTypes.Message,
          eventId: r'$emote',
          senderId: client.userID!,
          originServerTs: DateTime(2026, 12, 2, 10, 58),
          room: room,
        ),
        brightness: brightness,
      );
      final theme = Theme.of(tester.element(find.byType(Message)));
      final text = tester.widget<RichText>(
        find.text('* 😂', findRichText: true),
      );
      expect(colorOf(text.text, '*'), theme.colorScheme.onSurface);
      expect(await edgeColors(tester, '* 😂'), bare);
    });
  }

  testWidgets('a long press on a big emoji still opens its menu', (
    tester,
  ) async {
    final event = textEvent('🎉', own: true);
    final opened = await pumpMessage(tester, event);
    await tester.longPress(find.text('🎉', findRichText: true));
    await tester.pumpAndSettle();
    expect(opened, [event]);
  });

  testWidgets('the jump highlight lies over a big emoji, as over a photo', (
    tester,
  ) async {
    await pumpMessage(tester, textEvent('🎉', own: false));
    final highlight = tester.widget<BubbleHighlight>(
      find.ancestor(
        of: find.text('🎉', findRichText: true),
        matching: find.byType(BubbleHighlight),
      ),
    );
    expect(highlight.overContent, isTrue);
  });
}
