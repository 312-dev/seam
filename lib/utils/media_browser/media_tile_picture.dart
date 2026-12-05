// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'media_browser_source.dart';

/// How a grid tile or a link card gets its picture, loading a thumbnail's
/// worth of bytes but for a picture the server cannot make a thumbnail of,
/// whose file it then loads (see `MxcImage`).
enum MediaTilePicture {
  /// From the homeserver's thumbnail endpoint, by [MediaItemTile.tileAddress]:
  /// `MxcImage(uri: address, width: tile, height: tile, isThumbnail: true)`
  /// asks for the tile's size in device pixels, so the server sends a
  /// picture of about that size; where it has none to send, the file.
  byAddress,

  /// From the event, because the file is encrypted and the server cannot
  /// scale it: `MxcImage(event: source.eventFor(item), width: tile,
  /// height: tile)` downloads and decrypts the sender's thumbnail, or for
  /// an image without one the image itself, and decodes it at the tile's
  /// size.
  byEvent,

  /// The file at [MediaItemTile.tileAddress] itself, for a link whose
  /// preview picture is the site's icon ([MediaItem.thumbnailIsIcon]): a
  /// server cannot thumbnail the ICO most icons are, and an icon is small.
  icon,

  /// There is nothing small enough to show: a video without a thumbnail, a
  /// link without a preview image, audio, a file, a location. The tile
  /// draws an icon. Loading the attachment for a tile is never an option.
  none,
}

extension MediaItemTile on MediaItem {
  MediaTilePicture get tilePicture {
    if (encrypted) {
      return thumbnailMxc != null || kind == MediaKind.image
          ? MediaTilePicture.byEvent
          : MediaTilePicture.none;
    }
    if (tileAddress == null) return MediaTilePicture.none;
    return kind == MediaKind.link && thumbnailIsIcon
        ? MediaTilePicture.icon
        : MediaTilePicture.byAddress;
  }

  /// The `mxc://` address the server scales for a tile: an unencrypted
  /// image itself, and for a video or a link the thumbnail or preview
  /// picture that came with it; for a site icon, the address of the file
  /// drawn as it is. Null when [tilePicture] is neither
  /// [MediaTilePicture.byAddress] nor [MediaTilePicture.icon].
  Uri? get tileAddress {
    if (encrypted) return null;
    return switch (kind) {
      MediaKind.image => mxc ?? thumbnailMxc,
      MediaKind.video || MediaKind.link => thumbnailMxc,
      _ => null,
    };
  }
}
