// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:fluffychat/utils/media_browser/media_browser_source.dart';
import 'package:fluffychat/utils/media_browser/media_tile_picture.dart';
import 'package:flutter_test/flutter_test.dart';

MediaItem _item(
  MediaKind kind, {
  String? mxc = 'mxc://x/full',
  String? thumbnail,
  bool thumbnailIsIcon = false,
  bool encrypted = false,
}) => MediaItem(
  eventId: r'$e',
  roomId: '!r:x',
  kind: kind,
  sentAt: DateTime(2026),
  senderId: '@a:x',
  mxc: mxc == null ? null : Uri.parse(mxc),
  thumbnailMxc: thumbnail == null ? null : Uri.parse(thumbnail),
  thumbnailIsIcon: thumbnailIsIcon,
  encrypted: encrypted,
);

void main() {
  test('an image is scaled by the server from the image itself', () {
    final item = _item(MediaKind.image, thumbnail: 'mxc://x/thumb');
    expect(item.tilePicture, MediaTilePicture.byAddress);
    expect(item.tileAddress, Uri.parse('mxc://x/full'));
  });

  test('a video shows its thumbnail and is never loaded itself', () {
    final withThumbnail = _item(MediaKind.video, thumbnail: 'mxc://x/thumb');
    expect(withThumbnail.tilePicture, MediaTilePicture.byAddress);
    expect(withThumbnail.tileAddress, Uri.parse('mxc://x/thumb'));
    expect(_item(MediaKind.video).tilePicture, MediaTilePicture.none);
    expect(_item(MediaKind.video).tileAddress, isNull);
    expect(
      _item(MediaKind.video, encrypted: true).tilePicture,
      MediaTilePicture.none,
    );
  });

  test('encrypted pictures come from the event', () {
    final image = _item(MediaKind.image, encrypted: true);
    expect(image.tilePicture, MediaTilePicture.byEvent);
    expect(image.tileAddress, isNull);
    expect(
      _item(
        MediaKind.video,
        thumbnail: 'mxc://x/thumb',
        encrypted: true,
      ).tilePicture,
      MediaTilePicture.byEvent,
    );
  });

  test('a link shows its preview picture, other kinds none', () {
    expect(
      _item(MediaKind.link, mxc: null, thumbnail: 'mxc://x/p').tileAddress,
      Uri.parse('mxc://x/p'),
    );
    expect(_item(MediaKind.link, mxc: null).tilePicture, MediaTilePicture.none);
    for (final kind in [MediaKind.file, MediaKind.audio, MediaKind.location]) {
      expect(_item(kind).tilePicture, MediaTilePicture.none);
    }
  });

  test('a link whose preview picture is the site icon draws the file', () {
    final item = _item(
      MediaKind.link,
      mxc: null,
      thumbnail: 'mxc://x/favicon',
      thumbnailIsIcon: true,
    );
    expect(item.tilePicture, MediaTilePicture.icon);
    expect(item.tileAddress, Uri.parse('mxc://x/favicon'));
  });
}
