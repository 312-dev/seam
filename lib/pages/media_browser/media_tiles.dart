// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:typed_data';

import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pages/image_viewer/image_viewer.dart';
import 'package:fluffychat/pages/media_browser/media_channels.dart';
import 'package:fluffychat/utils/date_time_extension.dart';
import 'package:fluffychat/utils/matrix_sdk_extensions/event_extension.dart';
import 'package:fluffychat/utils/media_browser/media_browser_source.dart';
import 'package:fluffychat/utils/media_browser/media_tile_picture.dart';
import 'package:fluffychat/utils/url_launcher.dart';
import 'package:fluffychat/utils/video_poster.dart';
import 'package:fluffychat/widgets/mxc_image.dart';
import 'package:material_ui/material_ui.dart';
import 'package:matrix/matrix.dart' hide MediaKind;

/// What every tile and card of one media screen shares: the account, the
/// source the items come from, and the channel badges of a linked chat.
class MediaTileScope {
  final Client client;
  final MediaBrowserSource source;

  /// The channels of a linked chat; null for a single room.
  final MediaChannels? channels;

  const MediaTileScope(this.client, this.source, {this.channels});

  MediaChannel? channelOf(MediaItem item) => channels?[item.roomId];

  /// The sender's name as the room knows them, or "You".
  String senderName(BuildContext context, MediaItem item) {
    if (item.senderId == client.userID) return L10n.of(context).you;
    final room = client.getRoomById(item.roomId);
    return room
            ?.unsafeGetUserFromMemoryOrFallback(item.senderId)
            .calcDisplayname() ??
        item.senderId.localpart ??
        item.senderId;
  }
}

/// The byte cache the media browser's thumbnails live in, apart from the
/// chats', which a chat empties when it closes.
const mediaThumbnailCacheName = 'media_browser';

/// The cache key of [uri]'s thumbnail drawn [extent] logical pixels wide,
/// so a carousel's larger thumbnail does not stand in for a grid's.
String mediaThumbnailCacheKey(Uri uri, double extent) =>
    '$uri@${extent.round()}';

/// Opens [item]: a picture or video in the media viewer, a link or place in
/// the browser or maps app, and a file or voice message to save.
Future<void> openMediaItem(
  BuildContext context,
  MediaItem item,
  MediaTileScope scope,
) async {
  switch (item.kind) {
    case MediaKind.link || MediaKind.location:
      final url = item.url;
      if (url != null) await UrlLauncher(context, url.toString()).launchUrl();
    case MediaKind.image || MediaKind.video:
      final event = scope.source.eventFor(item);
      if (event != null) await showImageViewer(context, event);
    case MediaKind.file || MediaKind.audio:
      await scope.source.eventFor(item)?.saveFile(context);
  }
}

/// A square picture or video in a grid or carousel: the thumbnail, a play
/// glyph and the length for a video, and in a linked chat the channel's
/// badge in the corner.
class MediaThumbTile extends StatelessWidget {
  final MediaItem item;

  /// The tile's width in logical pixels; the thumbnail is asked for at this
  /// size times the device pixel ratio.
  final double extent;
  final MediaTileScope scope;
  final BorderRadius borderRadius;

  const MediaThumbTile({
    required this.item,
    required this.extent,
    required this.scope,
    this.borderRadius = BorderRadius.zero,
    super.key,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final channel = scope.channelOf(item);
    final duration = item.duration;
    final isVideo = item.kind == MediaKind.video;
    return Semantics(
      button: true,
      label: isVideo ? L10n.of(context).videos : L10n.of(context).images,
      child: ClipRRect(
        borderRadius: borderRadius,
        child: Material(
          color: theme.colorScheme.surfaceContainerHighest,
          child: InkWell(
            onTap: () => openMediaItem(context, item, scope),
            child: Stack(
              fit: StackFit.expand,
              children: [
                MediaThumbnail(item: item, extent: extent, scope: scope),
                if (isVideo) ...[
                  const Center(child: _PlayGlyph()),
                  if (duration != null)
                    Positioned(
                      right: 6,
                      bottom: 4,
                      child: Text(
                        _formatDuration(duration),
                        style: theme.textTheme.labelMedium?.copyWith(
                          color: Colors.white,
                          fontFeatures: const [FontFeature.tabularFigures()],
                          shadows: const [
                            Shadow(blurRadius: 4, color: Colors.black54),
                          ],
                        ),
                      ),
                    ),
                ],
                if (channel != null)
                  Positioned(
                    left: 4,
                    top: 4,
                    child: MediaChannelBadge(channel),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

String _formatDuration(Duration duration) {
  final minutes = duration.inMinutes;
  final seconds = (duration.inSeconds % 60).toString().padLeft(2, '0');
  if (minutes < 60) return '$minutes:$seconds';
  final hours = duration.inHours;
  final rest = (minutes % 60).toString().padLeft(2, '0');
  return '$hours:$rest:$seconds';
}

class _PlayGlyph extends StatelessWidget {
  const _PlayGlyph();

  @override
  Widget build(BuildContext context) => const DecoratedBox(
    decoration: BoxDecoration(color: Colors.white, shape: BoxShape.circle),
    child: Padding(
      padding: EdgeInsets.all(4),
      child: Icon(Icons.play_arrow_rounded, size: 20, color: Colors.black87),
    ),
  );
}

/// The thumbnail of a picture, video or link preview, fetched at [extent]
/// times the device pixel ratio (see [MediaItemTile.tilePicture]). An
/// encrypted file's thumbnail is decrypted through its event. Without a
/// thumbnail it draws an icon: a tile never loads the attachment itself.
class MediaThumbnail extends StatelessWidget {
  final MediaItem item;
  final double extent;
  final MediaTileScope scope;

  const MediaThumbnail({
    required this.item,
    required this.extent,
    required this.scope,
    super.key,
  });

  @override
  Widget build(BuildContext context) {
    switch (item.tilePicture) {
      case MediaTilePicture.none:
        // A video without a thumbnail shows the still cut from it when the
        // chat made one. Nothing is downloaded for a tile.
        final event = item.kind == MediaKind.video
            ? scope.source.eventFor(item)
            : null;
        if (event == null) return _placeholder(context);
        return _StoredPoster(
          event: event,
          extent: extent,
          placeholder: _placeholder,
        );
      case MediaTilePicture.byEvent:
        final event = scope.source.eventFor(item);
        if (event == null) return _placeholder(context);
        return MxcImage(
          event: event,
          width: extent,
          height: extent,
          fit: BoxFit.cover,
          isThumbnail: true,
          client: scope.client,
          cacheName: mediaThumbnailCacheName,
          cacheKey: '${item.id}@${extent.round()}',
          placeholder: _placeholder,
        );
      case MediaTilePicture.byAddress:
        final uri = item.tileAddress!;
        return MxcImage(
          uri: uri,
          width: extent,
          height: extent,
          fit: BoxFit.cover,
          isThumbnail: true,
          client: scope.client,
          cacheName: mediaThumbnailCacheName,
          cacheKey: mediaThumbnailCacheKey(uri, extent),
          placeholder: _placeholder,
        );
    }
  }

  Widget _placeholder(BuildContext context) => SizedBox(
    width: extent,
    height: extent,
    child: Icon(switch (item.kind) {
      MediaKind.video => Icons.movie_outlined,
      MediaKind.link => Icons.link_rounded,
      _ => Icons.image_outlined,
    }, color: Theme.of(context).colorScheme.onSurfaceVariant),
  );
}

/// The still cut from [event]'s video, when one is already stored, over
/// [placeholder]; it never makes one.
class _StoredPoster extends StatelessWidget {
  final Event event;
  final double extent;
  final Widget Function(BuildContext context) placeholder;

  const _StoredPoster({
    required this.event,
    required this.extent,
    required this.placeholder,
  });

  @override
  Widget build(BuildContext context) => FutureBuilder<Uint8List?>(
    future: VideoPoster.stored(event),
    initialData: VideoPoster.cached(event),
    builder: (context, snapshot) {
      final bytes = snapshot.data;
      if (bytes == null) return placeholder(context);
      return Image.memory(
        bytes,
        width: extent,
        height: extent,
        fit: BoxFit.cover,
        cacheWidth: (extent * MediaQuery.devicePixelRatioOf(context)).round(),
        errorBuilder: (context, _, _) => placeholder(context),
      );
    },
  );
}

/// A link as a rounded outlined card: the page's title, its domain, who
/// sent it and when, and its preview picture, or a link glyph on a tonal
/// circle when it has none.
class MediaLinkCard extends StatelessWidget {
  final MediaItem item;
  final MediaTileScope scope;

  /// The card's height; lists of links use it as their fixed item extent.
  static const height = 112.0;

  static const _previewExtent = 80.0;

  const MediaLinkCard({required this.item, required this.scope, super.key});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final url = item.url?.toString() ?? '';
    final host = item.url?.host ?? '';
    final title = item.title?.trim();
    final channel = scope.channelOf(item);
    return Card.outlined(
      margin: EdgeInsets.zero,
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(24),
        side: BorderSide(color: theme.colorScheme.outlineVariant),
      ),
      child: InkWell(
        onTap: () => openMediaItem(context, item, scope),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 16, 16, 16),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title == null || title.isEmpty ? url : title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.titleMedium,
                    ),
                    Text(
                      host.isEmpty ? url : host,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodyMedium?.copyWith(
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
                    const Spacer(),
                    _SenderLine(item: item, scope: scope, channel: channel),
                  ],
                ),
              ),
              const SizedBox(width: 12),
              if (item.tilePicture == MediaTilePicture.none)
                CircleAvatar(
                  radius: 24,
                  backgroundColor: theme.colorScheme.secondaryContainer,
                  foregroundColor: theme.colorScheme.onSecondaryContainer,
                  child: const Icon(Icons.link_rounded),
                )
              else
                ClipRRect(
                  borderRadius: BorderRadius.circular(16),
                  child: SizedBox.square(
                    dimension: _previewExtent,
                    child: MediaThumbnail(
                      item: item,
                      extent: _previewExtent,
                      scope: scope,
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

/// "Sender · date", after the channel's badge in a linked chat.
class _SenderLine extends StatelessWidget {
  final MediaItem item;
  final MediaTileScope scope;
  final MediaChannel? channel;
  final String? prefix;

  const _SenderLine({
    required this.item,
    required this.scope,
    required this.channel,
    this.prefix,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final channel = this.channel;
    return Row(
      children: [
        if (channel != null) ...[
          MediaChannelBadge(channel, size: 16),
          const SizedBox(width: 6),
        ],
        Expanded(
          child: Text(
            [
              ?prefix,
              scope.senderName(context, item),
              item.sentAt.localizedTime(context),
            ].join(' · '),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: theme.textTheme.bodySmall?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
        ),
      ],
    );
  }
}

/// A file, voice message or place as a list row: a tonal glyph for its
/// type, its name, and its size, sender and date.
class MediaFileRow extends StatelessWidget {
  final MediaItem item;
  final MediaTileScope scope;

  /// The row's height; lists of files use it as their fixed item extent.
  static const height = 72.0;

  const MediaFileRow({required this.item, required this.scope, super.key});

  IconData get _icon => switch (item.kind) {
    MediaKind.audio => Icons.graphic_eq_rounded,
    MediaKind.location => Icons.place_outlined,
    _ => switch (item.mimeType?.split('/').first) {
      'image' => Icons.image_outlined,
      'video' => Icons.movie_outlined,
      'audio' => Icons.audio_file_outlined,
      'text' => Icons.description_outlined,
      _ when item.mimeType == 'application/pdf' =>
        Icons.picture_as_pdf_outlined,
      _ when (item.mimeType ?? '').contains('zip') => Icons.folder_zip_outlined,
      _ => Icons.insert_drive_file_outlined,
    },
  };

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final l10n = L10n.of(context);
    final size = item.sizeBytes;
    final duration = item.duration;
    final title = switch (item.kind) {
      MediaKind.location => item.title ?? l10n.location,
      MediaKind.audio => item.fileName ?? item.title ?? l10n.voiceMessage,
      _ => item.fileName ?? item.title ?? l10n.files,
    };
    final detail = switch (item.kind) {
      MediaKind.audio when duration != null => _formatDuration(duration),
      MediaKind.location => _coordinates(item.url),
      _ when size != null => _formatSize(size),
      _ => null,
    };
    return InkWell(
      onTap: () => openMediaItem(context, item, scope),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
        child: Row(
          children: [
            Container(
              width: 48,
              height: 48,
              decoration: BoxDecoration(
                color: theme.colorScheme.secondaryContainer,
                borderRadius: BorderRadius.circular(12),
              ),
              child: Icon(_icon, color: theme.colorScheme.onSecondaryContainer),
            ),
            const SizedBox(width: 16),
            Expanded(
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                crossAxisAlignment: CrossAxisAlignment.start,
                spacing: 2,
                children: [
                  Text(
                    title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.bodyLarge,
                  ),
                  _SenderLine(
                    item: item,
                    scope: scope,
                    channel: scope.channelOf(item),
                    prefix: detail,
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// "12.4 MB" for [bytes].
String _formatSize(int bytes) {
  const units = ['B', 'KB', 'MB', 'GB'];
  var value = bytes.toDouble();
  var unit = 0;
  while (value >= 1000 && unit < units.length - 1) {
    value /= 1000;
    unit++;
  }
  final digits = unit == 0 || value >= 100 ? 0 : 1;
  return '${value.toStringAsFixed(digits)} ${units[unit]}';
}

/// "41.88, -87.62" for a `geo:` URI.
String? _coordinates(Uri? uri) {
  if (uri == null || uri.scheme != 'geo') return null;
  final parts = uri.path.split(';').first.split(',');
  if (parts.length < 2) return null;
  final lat = double.tryParse(parts[0]);
  final long = double.tryParse(parts[1]);
  if (lat == null || long == null) return null;
  return '${lat.toStringAsFixed(4)}, ${long.toStringAsFixed(4)}';
}
