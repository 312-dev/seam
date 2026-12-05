// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

// ignore_for_file: implementation_imports, depend_on_referenced_packages

import 'dart:io';
import 'dart:ui' as ui;

import 'package:emoji_picker_flutter/emoji_picker_flutter.dart';
import 'package:fluffychat/config/setting_keys.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pages/chat/events/message.dart';
import 'package:fluffychat/utils/platform_infos.dart';
import 'package:fluffychat/widgets/matrix.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:matrix/matrix.dart';
import 'package:matrix/src/models/timeline_chunk.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../utils/message_search/search_test_client.dart';

/// Stands in for the app's Matrix widget, which widgets only ask for its
/// client.
class _FakeMatrix extends MatrixState {
  final Client fakeClient;

  _FakeMatrix(this.fakeClient);

  @override
  Client get client => fakeClient;
}

/// A platform's colour emoji font that the host has, to draw the emoji the
/// way that platform does.
final (String, File)? _platformFont = [
  ('windows', File(r'C:\Windows\Fonts\seguiemj.ttf')),
  ('android', File('/usr/share/fonts/truetype/noto/NotoColorEmoji.ttf')),
].where((font) => font.$2.existsSync()).firstOrNull;

/// A big emoji with no bubble has no padding at its sides: its drawn edge
/// meets the edge the bubbles keep, the other person's on the left and the
/// user's on the right, and a reaction on it sits under the glyph rather
/// than under empty space. Drawn in the colour emoji font of a platform
/// whose side bearing the app knows, and skipped on a host without one.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Client client;
  late Room room;
  const bob = '@bob:example.com';
  final bigEmojis = {
    for (final category in defaultEmojiSet)
      for (final emoji in category.emoji) emoji.emoji,
  };

  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    await AppSettings.init(loadWebConfigFile: false);
    client = await createSearchTestClient();
    room = client.getRoomById('!726s6s6q:example.com')!;
    room.setState(
      StrippedStateEvent(
        type: EventTypes.RoomMember,
        stateKey: bob,
        senderId: bob,
        content: {'membership': 'join'},
      ),
    );
    final font = _platformFont;
    if (font != null) {
      await (FontLoader('PlatformEmoji')..addFont(
            Future.value(ByteData.sublistView(font.$2.readAsBytesSync())),
          ))
          .load();
    }
  });

  setUp(() => PlatformInfos.debugOperatingSystem = _platformFont?.$1);
  tearDown(() => PlatformInfos.debugOperatingSystem = null);

  final sent = DateTime(2026, 12, 2, 19, 30);
  Event text(String id, String body, {required bool own}) => Event(
    content: {'msgtype': 'm.text', 'body': body},
    type: EventTypes.Message,
    eventId: id,
    senderId: own ? client.userID! : bob,
    originServerTs: sent,
    room: room,
  );

  final shot = GlobalKey();

  /// Shows [events] one under another, each its own run, and returns the
  /// screen's pixels at four per dp.
  Future<(Uint8List, int)> pumpAndShoot(
    WidgetTester tester,
    List<Event> events, {
    List<Event> others = const [],
  }) async {
    tester.view.physicalSize = const Size(412, 900) * 2;
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);
    final timeline = Timeline(
      room: room,
      chunk: TimelineChunk(events: [...events.reversed, ...others]),
    );
    final base = ThemeData(brightness: Brightness.dark);
    await tester.pumpWidget(
      RepaintBoundary(
        key: shot,
        child: Provider<MatrixState>.value(
          value: _FakeMatrix(client),
          child: MaterialApp(
            theme: base.copyWith(
              textTheme: base.textTheme.apply(
                fontFamilyFallback: const ['PlatformEmoji'],
              ),
            ),
            localizationsDelegates: L10n.localizationsDelegates,
            supportedLocales: L10n.supportedLocales,
            home: Scaffold(
              body: ListView(
                children: [
                  for (final event in events)
                    KeyedSubtree(
                      key: ValueKey(event.eventId),
                      child: Message(
                        event,
                        bigEmojis: bigEmojis,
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
      find.byKey(shot),
    );
    final result = await tester.runAsync(() async {
      final image = await boundary.toImage(pixelRatio: 4);
      final data = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
      final width = image.width;
      image.dispose();
      return (data!.buffer.asUint8List(), width);
    });
    return result!;
  }

  /// Reading the pixels runs real time, in which a bubble may ask for its
  /// sender; let that request's timer run out.
  Future<void> settleAway(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(minutes: 1));
  }

  Finder textIn(String eventId, String body) => find.descendant(
    of: find.byKey(ValueKey(eventId)),
    matching: find.text(body, findRichText: true),
  );

  /// The box of the bubble around [body] in the message [eventId].
  Rect bubbleOf(WidgetTester tester, String eventId, String body) =>
      tester.getRect(
        find
            .ancestor(
              of: textIn(eventId, body),
              matching: find.byWidgetPredicate(
                (w) =>
                    w is Container &&
                    w.decoration is BoxDecoration &&
                    (w.decoration! as BoxDecoration).borderRadius
                        is BorderRadius &&
                    w.clipBehavior == Clip.antiAlias,
              ),
            )
            .first,
      );

  /// Where the glyphs of [body] in the message [eventId] are drawn: the
  /// pixels over the text's line, a little to either side of its box, that
  /// differ from the background at the screen's left edge.
  Rect inkOf(
    WidgetTester tester,
    (Uint8List, int) shot,
    String eventId,
    String body,
  ) {
    final (rgba, width) = shot;
    const scale = 4;
    final box = tester.getRect(textIn(eventId, body));
    int channel(int x, int y, int c) => rgba[(y * width + x) * 4 + c];
    final y0 = (box.top * scale).round();
    final y1 = (box.bottom * scale).round();
    final x0 = ((box.left - 24) * scale).round().clamp(0, width - 1);
    final x1 = ((box.right + 24) * scale).round().clamp(0, width - 1);
    var left = width, right = -1, top = y1, bottom = -1;
    for (var y = y0; y < y1; y++) {
      for (var x = x0; x <= x1; x++) {
        var differs = false;
        for (var c = 0; c < 3; c++) {
          if ((channel(x, y, c) - channel(1, y, c)).abs() > 40) differs = true;
        }
        if (!differs) continue;
        if (x < left) left = x;
        if (x > right) right = x;
        if (y < top) top = y;
        if (y > bottom) bottom = y;
      }
    }
    return Rect.fromLTRB(
      left / scale,
      top / scale,
      (right + 1) / scale,
      (bottom + 1) / scale,
    );
  }

  testWidgets(
    'a face emoji with no bubble meets the bubble edge, and its reaction '
    'sits under it',
    skip: _platformFont == null,
    (tester) async {
      final theirs = text(
        r'$theirs',
        'Did you see the final score?',
        own: false,
      );
      final theirFace = text(r'$theirFace', '😂', own: false);
      final mine = text(r'$mine', 'Unreal', own: true);
      final myFace = text(r'$myFace', '😂', own: true);
      final reaction = Event(
        content: {
          'm.relates_to': {
            'rel_type': RelationshipTypes.reaction,
            'event_id': myFace.eventId,
            'key': '❤️',
          },
        },
        type: EventTypes.Reaction,
        eventId: r'$react',
        senderId: bob,
        originServerTs: sent,
        room: room,
      );
      final shot = await pumpAndShoot(
        tester,
        [theirs, theirFace, mine, myFace],
        others: [reaction],
      );

      final theirEdge = bubbleOf(tester, theirs.eventId, theirs.body).left;
      final myEdge = bubbleOf(tester, mine.eventId, mine.body).right;
      final theirInk = inkOf(tester, shot, theirFace.eventId, '😂');
      final myInk = inkOf(tester, shot, myFace.eventId, '😂');
      expect(
        theirInk.left,
        moreOrLessEquals(theirEdge, epsilon: 0.5),
        reason: "the other person's face against their bubbles' edge",
      );
      expect(
        myInk.right,
        moreOrLessEquals(myEdge, epsilon: 0.5),
        reason: "the user's face against their bubbles' edge",
      );
      final heart = tester.getRect(
        find.descendant(
          of: find.byKey(ValueKey(myFace.eventId)),
          matching: find.text('❤️', findRichText: true),
        ),
      );
      expect(heart.center.dx, inInclusiveRange(myInk.left, myInk.right));
      expect(heart.top, greaterThan(myInk.center.dy));
      await settleAway(tester);
    },
  );

  testWidgets(
    'emoji in a bubble keep the text padding',
    skip: _platformFont == null,
    (tester) async {
      final two = text(r'$two', '😂😂', own: false);
      final question = text(r'$question', 'Did you see it?', own: false);
      final reply = Event(
        content: {
          'msgtype': 'm.text',
          'body': '😂',
          'm.relates_to': {
            'm.in_reply_to': {'event_id': question.eventId},
          },
        },
        type: EventTypes.Message,
        eventId: r'$reply',
        senderId: bob,
        originServerTs: sent,
        room: room,
      );
      await pumpAndShoot(tester, [question, two, reply]);
      // Two emoji are drawn small, in a bubble padded on both sides.
      final twoBubble = bubbleOf(tester, two.eventId, '😂😂');
      final twoBox = tester.getRect(textIn(two.eventId, '😂😂'));
      expect(twoBox.left - twoBubble.left, 16);
      expect(twoBubble.right - twoBox.right, 16);
      // A reply's bubble is as wide as its quote: the emoji keeps its 16dp
      // from the edge it starts at.
      final replyBubble = bubbleOf(tester, reply.eventId, '😂');
      final replyBox = tester.getRect(textIn(reply.eventId, '😂'));
      expect(replyBox.left - replyBubble.left, 16);
      await settleAway(tester);
    },
  );
}
