// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

// ignore_for_file: depend_on_referenced_packages

// Renders link cards through the real chat page on an Android phone (412 by
// 915 at 200%), light and dark, to build/link_cards/<theme>_<frame>.png,
// for comparing with the approved mockups:
//
//   own        a link on its own and a link with words, from the user
//   incoming   the same from Sam, on the left
//   youtube    a YouTube link before its play button is tapped
//   playing    the same after the tap, with a stand-in for the player
//   spotify    a Spotify track's strip before its play button is tapped
//
//   flutter test test/mockups/link_cards_built_test.dart

import 'dart:io';
import 'dart:ui' as ui;

import 'package:fluffychat/widgets/inline_embed_player.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../pages/chat/link_cards_harness.dart';

const _out = 'build/link_cards';

enum _Frame { own, incoming, youtube, playing, spotify }

void main() {
  late LinkCardClient client;
  var run = 0;

  setUpAll(loadLinkCardFonts);

  setUp(() async {
    run++;
    client = await setUpLinkCards('link cards built $run');
    InlineEmbedPlayer.debugSupported = true;
    // A dark frame with a scrubber, where YouTube's player would be.
    InlineEmbedPlayer.debugBuilder = (context, embed, handle) => ColoredBox(
      color: Colors.black,
      child: Stack(
        children: [
          const Center(
            child: Icon(Icons.dark_mode, color: Colors.white70, size: 48),
          ),
          Positioned(
            left: 10,
            right: 10,
            bottom: 10,
            child: Row(
              children: [
                const Text(
                  '3:32',
                  style: TextStyle(color: Colors.white, fontSize: 12),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: LinearProgressIndicator(
                    value: 0.28,
                    color: const Color(0xFFFF0033),
                    backgroundColor: Colors.white24,
                  ),
                ),
                const SizedBox(width: 8),
                const Icon(Icons.fullscreen, color: Colors.white, size: 20),
              ],
            ),
          ),
        ],
      ),
    );
  });

  tearDown(() async {
    InlineEmbedPlayer.debugSupported = null;
    InlineEmbedPlayer.debugBuilder = null;
    await tearDownLinkCards(client);
  });

  for (final brightness in Brightness.values) {
    for (final frame in _Frame.values) {
      testWidgets('${brightness.name} ${frame.name}', (tester) async {
        final room = linkCardChat(client, '!built$run:x', switch (frame) {
          _Frame.own => [
            (storyLink, true),
            ('watch this lol $youTubeLink', true),
          ],
          _Frame.incoming => [
            (storyLink, false),
            ('this is wild $youTubeLink', false),
          ],
          _Frame.youtube || _Frame.playing => [(youTubeLink, true)],
          _Frame.spotify => [('this one', false), (spotifyLink, false)],
        });
        const shot = ValueKey('shot');
        await pumpLinkCardChat(
          tester,
          client,
          room,
          brightness: brightness,
          boundaryKey: shot,
        );
        if (frame == _Frame.playing) {
          await tester.tap(find.byTooltip('Play video'));
          await settleLinkCards(tester);
        }
        final boundary = tester.renderObject<RenderRepaintBoundary>(
          find.byKey(shot),
        );
        await tester.runAsync(() async {
          final image = await boundary.toImage(pixelRatio: 2);
          final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
          image.dispose();
          File('$_out/${brightness.name}_${frame.name}.png')
            ..createSync(recursive: true)
            ..writeAsBytesSync(bytes!.buffer.asUint8List());
        });
        await unpumpLinkCardChat(tester);
      });
    }
  }
}
