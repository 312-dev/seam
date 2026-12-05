// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:fluffychat/widgets/inline_embed_player.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  InlineEmbed? embed(String link) => InlineEmbed.of(Uri.parse(link));

  group('YouTube', () {
    test('plays watch, youtu.be, shorts and live links', () {
      for (final link in [
        'https://www.youtube.com/watch?v=X7sbn9LMZOg',
        'https://youtube.com/watch?v=X7sbn9LMZOg&pp=ygUY',
        'https://m.youtube.com/watch?v=X7sbn9LMZOg',
        'https://youtu.be/X7sbn9LMZOg',
        'https://www.youtube.com/shorts/X7sbn9LMZOg',
        'https://www.youtube.com/live/X7sbn9LMZOg',
      ]) {
        final found = embed(link);
        expect(found?.provider, 'youtube', reason: link);
        expect(found?.id, 'X7sbn9LMZOg', reason: link);
        expect(found?.embedUrl.host, 'www.youtube-nocookie.com');
        expect(found?.embedUrl.path, '/embed/X7sbn9LMZOg');
      }
    });

    test('starts at the time the link gives', () {
      expect(
        embed(
          'https://youtu.be/X7sbn9LMZOg?t=90',
        )!.embedUrl.queryParameters['start'],
        '90',
      );
      expect(
        embed(
          'https://www.youtube.com/watch?v=X7sbn9LMZOg&t=1m30s',
        )!.embedUrl.queryParameters['start'],
        '90',
      );
      expect(
        embed('https://youtu.be/X7sbn9LMZOg')!.embedUrl.queryParameters,
        isNot(contains('start')),
      );
    });

    test('leaves channels, playlists and lookalikes alone', () {
      for (final link in [
        'https://www.youtube.com/@veritasium',
        'https://www.youtube.com/playlist?list=PL123',
        'https://www.youtube.com/watch?v=short',
        'https://notyoutube.com/watch?v=X7sbn9LMZOg',
        'https://youtu.be/X7sbn9LMZOg/extra',
      ]) {
        expect(embed(link), isNull, reason: link);
      }
    });
  });

  test('Vimeo plays public, unlisted and player links without tracking', () {
    final public = embed('https://vimeo.com/76979871')!;
    expect(public.provider, 'vimeo');
    expect(public.embedUrl.host, 'player.vimeo.com');
    expect(public.embedUrl.path, '/video/76979871');
    expect(public.embedUrl.queryParameters['dnt'], '1');
    expect(
      embed('https://vimeo.com/76979871/abc123')!.embedUrl.queryParameters['h'],
      'abc123',
    );
    expect(embed('https://player.vimeo.com/video/76979871')?.id, '76979871');
    expect(embed('https://vimeo.com/channels/staffpicks'), isNull);
  });

  test('Spotify plays tracks, albums, playlists and episodes in a strip', () {
    for (final kind in ['track', 'album', 'playlist', 'episode']) {
      final found = embed(
        'https://open.spotify.com/intl-de/$kind/4cOdK2wGLETKBW3PvgPWqT?si=x',
      )!;
      expect(found.provider, 'spotify');
      expect(
        found.embedUrl.toString(),
        'https://open.spotify.com/embed/$kind/4cOdK2wGLETKBW3PvgPWqT',
      );
      expect(found.isStrip, isTrue);
      expect(found.height, 152);
    }
    expect(
      embed('https://open.spotify.com/artist/0kbYTNQb4Pb1rPbbaF0pT4'),
      isNull,
    );
  });

  test('Apple Music plays albums, songs and playlists in a strip', () {
    final track = embed(
      'https://music.apple.com/us/album/blue-in-green/1440858598?i=1440858609',
    )!;
    expect(track.provider, 'applemusic');
    expect(
      track.embedUrl.toString(),
      'https://embed.music.apple.com/us/album/blue-in-green/1440858598'
      '?i=1440858609',
    );
    expect(track.height, 175);
    expect(track.pauseScript, isNull);
    expect(
      embed(
        'https://music.apple.com/gb/playlist/chill/pl.u-123',
      )?.embedUrl.path,
      '/gb/playlist/chill/pl.u-123',
    );
    expect(
      embed('https://music.apple.com/us/artist/miles-davis/44984'),
      isNull,
    );
  });

  test('a plain page has no player', () {
    expect(embed('https://example.com/story'), isNull);
  });
}
