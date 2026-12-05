// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:fluffychat/config/setting_keys.dart';
import 'package:fluffychat/utils/link_preview.dart';
import 'package:fluffychat/utils/url_launcher.dart';
import 'package:fluffychat/widgets/mxc_image.dart';
import 'package:material_ui/material_ui.dart';
import 'package:matrix/matrix.dart';

/// The link preview cards under a text message. Previews the event carries
/// (`com.beeper.linkpreviews`, set by the bridges) are shown as they are;
/// otherwise the first link in the body (a reply's own text, not the message
/// it quotes) is looked up on the homeserver, as
/// [shouldFetchServerPreview] and the link preview settings allow. Shows
/// nothing when there is no preview.
class LinkPreviews extends StatelessWidget {
  final Event event;
  final Color textColor;

  const LinkPreviews({super.key, required this.event, required this.textColor});

  @override
  Widget build(BuildContext context) {
    final bridged = bridgeLinkPreviews(event);
    if (bridged != null) {
      if (bridged.isEmpty) return const SizedBox.shrink();
      return Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          for (final preview in bridged)
            LinkPreviewCard(
              preview: preview,
              client: event.room.client,
              textColor: textColor,
            ),
        ],
      );
    }

    if (!shouldFetchServerPreview(
      event,
      enabled: AppSettings.linkPreviews.value,
      inEncryptedRooms: AppSettings.linkPreviewsInEncryptedRooms.value,
    )) {
      return const SizedBox.shrink();
    }
    // A reply's body starts with the quoted message; its links are not
    // this message's own.
    final link = firstLinkIn(
      event.calcUnlocalizedBody(hideReply: event.inReplyToEventId() != null),
    );
    if (link == null) return const SizedBox.shrink();

    return FutureBuilder<LinkPreviewData?>(
      future: serverLinkPreview(event.room.client, link),
      builder: (context, snapshot) {
        final preview = snapshot.data;
        if (preview == null) return const SizedBox.shrink();
        return LinkPreviewCard(
          preview: preview,
          client: event.room.client,
          textColor: textColor,
        );
      },
    );
  }
}

/// One link preview: a picture of the page above its title, description and
/// site, or, when the only picture is the site's icon
/// ([LinkPreviewData.imageIsIcon]), that icon small beside the text, as
/// iMessage and Google Messages show such links. A picture that cannot load
/// takes no space, so the card never shows an empty box.
class LinkPreviewCard extends StatelessWidget {
  final LinkPreviewData preview;
  final Client client;
  final Color textColor;

  static const double maxWidth = 320;

  /// The site icon's side: the height of a title line and the site line.
  static const double iconSize = 36;

  const LinkPreviewCard({
    super.key,
    required this.preview,
    required this.client,
    required this.textColor,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final image = preview.image;
    final icon = preview.imageIsIcon;
    final width = preview.imageWidth;
    final height = preview.imageHeight;
    // Wide banners keep their shape; tall or unknown images are cropped to
    // a 1.91:1 OpenGraph card so one portrait photo cannot fill the screen.
    final aspectRatio = width != null && height != null && height > 0
        ? (width / height).clamp(1.0, 2.5)
        : 1.91;
    final title = preview.title;
    final description = preview.description;
    final site = preview.siteName ?? preview.url.host;

    final text = Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (title != null)
          Text(
            title,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: theme.textTheme.titleSmall?.copyWith(color: textColor),
          ),
        if (description != null)
          Text(
            description,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: theme.textTheme.bodySmall?.copyWith(
              color: textColor.withAlpha(200),
            ),
          ),
        Text(
          site,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: theme.textTheme.labelSmall?.copyWith(
            color: textColor.withAlpha(160),
          ),
        ),
      ],
    );

    return Padding(
      padding: const EdgeInsets.fromLTRB(8, 0, 8, 8),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: maxWidth),
        child: Material(
          color: textColor.withAlpha(20),
          borderRadius: BorderRadius.circular(12),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: () =>
                UrlLauncher(context, preview.url.toString()).launchUrl(),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (image != null && !icon)
                  _PreviewImage(
                    key: ValueKey(image),
                    uri: image,
                    client: client,
                    heroAspectRatio: aspectRatio,
                  ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(12, 8, 12, 10),
                  child: image != null && icon
                      ? Row(
                          children: [
                            _PreviewImage(
                              key: ValueKey(image),
                              uri: image,
                              client: client,
                            ),
                            Expanded(child: text),
                          ],
                        )
                      : text,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// A link preview's picture: above the text when [heroAspectRatio] is
/// given, else a [LinkPreviewCard.iconSize] site icon before it.
///
/// A hero asks for the thumbnail first and, when that fails, for the
/// original once. An icon asks for the original straight away: a server
/// cannot thumbnail the ICO most icons are, and the file is small. Once
/// nothing can be shown, the picture takes no space at all.
class _PreviewImage extends StatefulWidget {
  final Uri uri;
  final Client client;
  final double? heroAspectRatio;

  const _PreviewImage({
    super.key,
    required this.uri,
    required this.client,
    this.heroAspectRatio,
  });

  @override
  State<_PreviewImage> createState() => _PreviewImageState();
}

class _PreviewImageState extends State<_PreviewImage> {
  late bool _thumbnail = widget.heroAspectRatio != null;
  bool _failed = false;

  void _onError() => setState(() {
    if (_thumbnail) {
      _thumbnail = false;
    } else {
      _failed = true;
    }
  });

  @override
  Widget build(BuildContext context) {
    if (_failed) return const SizedBox.shrink();
    final aspectRatio = widget.heroAspectRatio;
    if (aspectRatio == null) {
      const size = LinkPreviewCard.iconSize;
      return Padding(
        padding: const EdgeInsetsDirectional.only(end: 12),
        child: MxcImage(
          uri: widget.uri,
          client: widget.client,
          fit: BoxFit.contain,
          width: size,
          height: size,
          isThumbnail: false,
          borderRadius: BorderRadius.circular(8),
          // Holds the icon's place, so the text does not move when it
          // arrives.
          placeholder: (_) => const SizedBox.square(dimension: size),
          onError: _onError,
        ),
      );
    }
    return AspectRatio(
      aspectRatio: aspectRatio,
      child: MxcImage(
        // A new image for the original, which loads from scratch.
        key: ValueKey(_thumbnail),
        uri: widget.uri,
        client: widget.client,
        fit: BoxFit.cover,
        width: LinkPreviewCard.maxWidth,
        height: LinkPreviewCard.maxWidth / aspectRatio,
        isThumbnail: _thumbnail,
        placeholder: (_) => const SizedBox.shrink(),
        onError: _onError,
      ),
    );
  }
}
