// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:math';

import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pages/media_browser/media_tiles.dart';
import 'package:fluffychat/utils/media_browser/media_browser_source.dart';
import 'package:material_ui/material_ui.dart';

/// The media of a chat in its details: an "Images" row with how many there
/// are, a carousel of the latest pictures, and a "Videos, links & more" row
/// that opens the media browser.
class ChatMediaCard extends StatefulWidget {
  final MediaBrowserSource source;
  final MediaTileScope scope;

  /// Opens the media browser, on one kind or on the overview when null.
  final void Function(MediaKind? kind) onOpen;

  const ChatMediaCard({
    required this.source,
    required this.scope,
    required this.onOpen,
    super.key,
  });

  /// How many pictures the carousel holds at most.
  static const carouselItems = 12;

  static const carouselHeight = 176.0;

  @override
  State<ChatMediaCard> createState() => _ChatMediaCardState();
}

class _ChatMediaCardState extends State<ChatMediaCard> {
  @override
  void initState() {
    super.initState();
    final source = widget.source;
    if (source.items(MediaKind.image).value.isEmpty &&
        source.hasMore(MediaKind.image)) {
      source
          .loadMore(MediaKind.image, pageSize: ChatMediaCard.carouselItems)
          .catchError((_) {});
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final l10n = L10n.of(context);
    final source = widget.source;
    return Card.filled(
      margin: EdgeInsets.zero,
      color: theme.colorScheme.surfaceContainer,
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
      child: ValueListenableBuilder<List<MediaItem>>(
        valueListenable: source.items(MediaKind.image),
        builder: (context, images, _) {
          // Until every image is loaded the count is a lower bound.
          final count = max(
            source.knownCount(MediaKind.image) ?? 0,
            images.length,
          );
          final countLabel = count > 99
              ? l10n.mediaCountMore(99)
              : source.hasMore(MediaKind.image)
              ? l10n.mediaCountMore(count)
              : '$count';
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (images.isNotEmpty) ...[
                _CardRow(
                  icon: Icons.image_outlined,
                  label: l10n.images,
                  trailing: Text(
                    countLabel,
                    style: theme.textTheme.titleMedium?.copyWith(
                      color: theme.colorScheme.primary,
                    ),
                  ),
                  onTap: () => widget.onOpen(MediaKind.image),
                ),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  child: SizedBox(
                    height: ChatMediaCard.carouselHeight,
                    child: _ImageCarousel(images: images, scope: widget.scope),
                  ),
                ),
                const SizedBox(height: 8),
              ],
              _CardRow(
                icon: Icons.link_rounded,
                label: l10n.videosLinksAndMore,
                onTap: () => widget.onOpen(null),
              ),
            ],
          );
        },
      ),
    );
  }
}

class _CardRow extends StatelessWidget {
  final IconData icon;
  final String label;
  final Widget? trailing;
  final VoidCallback onTap;

  const _CardRow({
    required this.icon,
    required this.label,
    required this.onTap,
    this.trailing,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 18),
        child: Row(
          spacing: 16,
          children: [
            Icon(icon, color: theme.colorScheme.onSurfaceVariant),
            Expanded(
              child: Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.titleMedium?.copyWith(
                  fontWeight: FontWeight.w400,
                ),
              ),
            ),
            ?trailing,
            Icon(
              Icons.chevron_right_rounded,
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ],
        ),
      ),
    );
  }
}

/// The latest pictures as a Material 3 multi-browse carousel: one large
/// item, a medium one, and a small one peeking at the edge.
class _ImageCarousel extends StatelessWidget {
  final List<MediaItem> images;
  final MediaTileScope scope;

  const _ImageCarousel({required this.images, required this.scope});

  @override
  Widget build(BuildContext context) {
    final count = min(images.length, ChatMediaCard.carouselItems);
    // The large item is about this wide; its thumbnail is asked for at
    // that size, and the narrower items crop the same picture.
    const extent = ChatMediaCard.carouselHeight * 1.6;
    // The builder form of CarouselView hands its items over as they are,
    // without the padding, shape and tap handling the children form adds,
    // so each item brings its own.
    return CarouselView.weightedBuilder(
      flexWeights: count >= 3
          ? const [5, 3, 1]
          : count == 2
          ? const [3, 2]
          : const [1],
      itemSnapping: true,
      shrinkExtent: 40,
      itemCount: count,
      itemBuilder: (context, i) {
        final item = images[i];
        return Padding(
          key: ValueKey(item.eventId),
          padding: const EdgeInsets.symmetric(horizontal: 4),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(28),
            child: Stack(
              fit: StackFit.expand,
              children: [
                MediaThumbnail(item: item, extent: extent, scope: scope),
                Material(
                  type: MaterialType.transparency,
                  child: InkWell(
                    onTap: () => openMediaItem(context, item, scope),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}
