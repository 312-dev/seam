// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

// ignore_for_file: depend_on_referenced_packages

// Link cards in the real chat page: a link on its own is a card with no
// bubble, a link with words is a text bubble and a card, the card's long
// press offers the link, a YouTube card plays only once its play button is
// tapped, and with previews off the link stays plain text.

import 'package:fluffychat/config/setting_keys.dart';
import 'package:fluffychat/config/themes.dart';
import 'package:fluffychat/pages/chat/events/link_preview_card.dart';
import 'package:fluffychat/widgets/inline_embed_player.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'link_cards_harness.dart';

void main() {
  late LinkCardClient client;
  var run = 0;
  final playersBuilt = <InlineEmbed>[];

  setUp(() async {
    run++;
    client = await setUpLinkCards('link cards $run');
    playersBuilt.clear();
    InlineEmbedPlayer.debugSupported = true;
    InlineEmbedPlayer.debugBuilder = (context, embed, handle) {
      playersBuilt.add(embed);
      return ColoredBox(
        key: const ValueKey('fake-player'),
        color: Colors.black,
        child: Center(
          child: Text(
            'player ${embed.id}',
            style: const TextStyle(color: Colors.white),
          ),
        ),
      );
    };
  });

  tearDown(() async {
    InlineEmbedPlayer.debugSupported = null;
    InlineEmbedPlayer.debugBuilder = null;
    await tearDownLinkCards(client);
  });

  final card = find.byType(LinkPreviewCard);

  /// Boxes painted in the user's own bubble colour that hold [finder].
  Finder ownBubblesAround(WidgetTester tester, Finder finder) {
    final bubble = Theme.of(tester.element(finder)).ownBubbleColors(null).$1;
    bool painted(Decoration? decoration) =>
        decoration is BoxDecoration && decoration.color == bubble;
    return find.ancestor(
      of: finder,
      matching: find.byWidgetPredicate(
        (widget) =>
            (widget is Container && painted(widget.decoration)) ||
            (widget is DecoratedBox && painted(widget.decoration)),
      ),
    );
  }

  testWidgets('a link on its own is a card with no bubble and no URL text', (
    tester,
  ) async {
    final room = linkCardChat(client, '!only$run:x', [(storyLink, true)]);
    await pumpLinkCardChat(tester, client, room);

    expect(card, findsOneWidget);
    expect(find.text('The night the lights went out'), findsOneWidget);
    expect(find.text('example.com'), findsOneWidget);
    expect(ownBubblesAround(tester, card), findsNothing);
    expect(
      find.textContaining('example.com/story', findRichText: true),
      findsNothing,
    );
    await unpumpLinkCardChat(tester);
  });

  testWidgets('a link with words is a text bubble and a card of its own', (
    tester,
  ) async {
    final room = linkCardChat(client, '!words$run:x', [
      ('watch this lol $youTubeLink', true),
    ]);
    await pumpLinkCardChat(tester, client, room);

    final words = find.textContaining('watch this lol', findRichText: true);
    expect(words, findsOneWidget);
    expect(card, findsOneWidget);
    expect(ownBubblesAround(tester, words.first), findsWidgets);
    expect(ownBubblesAround(tester, card), findsNothing);
    // The link the card stands for is not repeated in the words.
    expect(
      find.textContaining('youtube.com/watch', findRichText: true),
      findsNothing,
    );
    await unpumpLinkCardChat(tester);
  });

  testWidgets('a long press on a card offers to copy the link', (tester) async {
    String? copied;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'Clipboard.setData') {
          copied = (call.arguments as Map)['text'] as String?;
        }
        return null;
      },
    );
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        null,
      ),
    );
    final room = linkCardChat(client, '!copy$run:x', [
      ('watch this lol $youTubeLink', true),
    ]);
    await pumpLinkCardChat(tester, client, room);

    await tester.longPress(find.text('What if the sun suddenly went out?'));
    await settleLinkCards(tester);
    final copyLink = find.text('Copy link');
    expect(copyLink, findsOneWidget);
    await tester.tap(copyLink);
    await settleLinkCards(tester);
    expect(copied, youTubeLink);
    await unpumpLinkCardChat(tester);
  });

  testWidgets('a YouTube card shows a play button and plays only on a tap', (
    tester,
  ) async {
    final room = linkCardChat(client, '!yt$run:x', [(youTubeLink, false)]);
    await pumpLinkCardChat(tester, client, room);

    final play = find.byTooltip('Play video');
    expect(play, findsOneWidget);
    expect(find.byKey(const ValueKey('fake-player')), findsNothing);
    expect(playersBuilt, isEmpty);

    await tester.tap(play);
    await settleLinkCards(tester);
    expect(find.byKey(const ValueKey('fake-player')), findsOneWidget);
    expect(playersBuilt.single.id, 'X7sbn9LMZOg');
    expect(playersBuilt.single.embedUrl.host, 'www.youtube-nocookie.com');
    expect(play, findsNothing);
    await unpumpLinkCardChat(tester);
  });

  testWidgets('an old message gets the card and the play button too', (
    tester,
  ) async {
    final room = linkCardChat(client, '!old$run:x', [
      (youTubeLink, true),
    ], start: DateTime(2019, 3, 14, 9, 30));
    await pumpLinkCardChat(tester, client, room);

    expect(card, findsOneWidget);
    expect(find.byTooltip('Play video'), findsOneWidget);
    await unpumpLinkCardChat(tester);
  });

  testWidgets('with previews off the link stays plain text in its bubble', (
    tester,
  ) async {
    await AppSettings.linkPreviews.setItem(false);
    final room = linkCardChat(client, '!off$run:x', [(youTubeLink, true)]);
    await pumpLinkCardChat(tester, client, room);

    expect(card, findsNothing);
    final link = find.textContaining(
      'youtube.com/watch?v=X7sbn9LMZOg',
      findRichText: true,
    );
    expect(link, findsOneWidget);
    expect(ownBubblesAround(tester, link), findsWidgets);
    expect(client.previewLookups, isEmpty);
    await unpumpLinkCardChat(tester);
  });
}
