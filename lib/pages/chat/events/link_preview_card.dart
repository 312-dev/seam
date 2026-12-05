// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:fluffychat/config/setting_keys.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/utils/link_preview.dart';
import 'package:fluffychat/utils/url_launcher.dart';
import 'package:fluffychat/widgets/inline_embed_player.dart';
import 'package:fluffychat/widgets/mxc_image.dart';
import 'package:material_ui/material_ui.dart';
import 'package:matrix/matrix.dart';

/// Finds the link preview cards of a text message and hands them to
/// [builder], which lays the message out around them: an empty list while
/// there is none (yet), so the message first shows as plain text.
///
/// Previews the event carries (`com.beeper.linkpreviews`, set by the
/// bridges) are used as they are. Otherwise the first link of the message's
/// own text (a reply's, not the message it quotes) is looked up on the
/// homeserver, as [shouldFetchServerPreview] and the link preview settings
/// allow. The lookup is made when the message is built, however old it is,
/// and an answer already in the session's cache is used from the first
/// frame, so a message scrolled back to keeps its layout.
class LinkCardsBuilder extends StatelessWidget {
  final Event event;
  final Widget Function(BuildContext context, List<LinkPreviewData> cards)
  builder;

  const LinkCardsBuilder({
    super.key,
    required this.event,
    required this.builder,
  });

  static const _textTypes = {
    MessageTypes.Text,
    MessageTypes.Notice,
    MessageTypes.Emote,
  };

  @override
  Widget build(BuildContext context) {
    if (event.type != EventTypes.Message ||
        !_textTypes.contains(event.messageType) ||
        event.redacted) {
      return builder(context, const []);
    }
    final bridged = bridgeLinkPreviews(event);
    if (bridged != null) return builder(context, bridged);

    if (!shouldFetchServerPreview(
      event,
      enabled: AppSettings.linkPreviews.value,
      inEncryptedRooms: AppSettings.linkPreviewsInEncryptedRooms.value,
    )) {
      return builder(context, const []);
    }
    final link = firstLinkIn(ownTextOf(event));
    if (link == null) return builder(context, const []);

    final client = event.room.client;
    final settled = settledServerLinkPreview(client, link);
    if (settled.settled) {
      final preview = settled.preview;
      return builder(context, preview == null ? const [] : [preview]);
    }
    return FutureBuilder<LinkPreviewData?>(
      future: serverLinkPreview(client, link),
      builder: (context, snapshot) {
        final preview = snapshot.data;
        return builder(context, preview == null ? const [] : [preview]);
      },
    );
  }
}

/// One link preview as a card of its own beside the message's bubble, as
/// iMessage shows links: the page's picture on top and a footer with its
/// title and site. The card is the theme's neutral surface in light and
/// dark alike, so a thumbnail never sits on the bubble colour. Without a
/// picture the card is the footer alone; a site icon
/// ([LinkPreviewData.imageIsIcon]) sits small beside the footer's text. A
/// picture that cannot load takes no space, so the card never shows an
/// empty box.
///
/// A link [InlineEmbed] can play gets a play button: a video (YouTube,
/// Vimeo, or a video file the page offers as `og:video`) over its picture, and an audio player (Spotify, Apple Music) on a strip of
/// the player's height ([_buildStrip]). Tapping it swaps the picture or the
/// strip for the provider's player ([InlineEmbedPlayer]) where the
/// platform can play it (a web view for a provider's page, the app's video
/// player for a file), or opens the link in the browser where it cannot.
/// Until then nothing is loaded from the provider or the file's host: the
/// picture and title come from the homeserver. The player pauses when it
/// scrolls out of view and stops when the chat closes. Tapping the card
/// anywhere else opens the link.
class LinkPreviewCard extends StatefulWidget {
  final LinkPreviewData preview;
  final Client client;

  /// The link as the message has it, which decides what plays inline (the
  /// page's own [LinkPreviewData.url] can name another address).
  final Uri? link;

  /// The card's corners: those of a bubble in the same place.
  final BorderRadius borderRadius;

  /// The card's width, at most: about two thirds of a phone's width, as
  /// iMessage draws a link.
  static const double width = 280;

  /// The site icon's side: the height of a title line and the site line.
  static const double iconSize = 36;

  const LinkPreviewCard({
    super.key,
    required this.preview,
    required this.client,
    required this.borderRadius,
    this.link,
  });

  @override
  State<LinkPreviewCard> createState() => _LinkPreviewCardState();
}

class _LinkPreviewCardState extends State<LinkPreviewCard> {
  InlineEmbedHandle? _player;
  ScrollPosition? _scroll;
  bool _inView = true;
  bool _checkScheduled = false;

  InlineEmbed? get _embed {
    final link = widget.link;
    final preview = widget.preview;
    final video = preview.video;
    return (link == null ? null : InlineEmbed.of(link)) ??
        InlineEmbed.of(preview.url) ??
        (video == null
            ? null
            : InlineEmbed.videoFile(
                video,
                width: preview.videoWidth,
                height: preview.videoHeight,
              ));
  }

  void _openLink() => UrlLauncher(
    context,
    (widget.link ?? widget.preview.url).toString(),
  ).launchUrl();

  void _play() {
    final embed = _embed;
    if (embed == null || !InlineEmbedPlayer.supportedFor(embed)) {
      return _openLink();
    }
    setState(() => _player = InlineEmbedHandle());
    _scroll = Scrollable.maybeOf(context)?.position
      ?..addListener(_pauseWhenOutOfView);
  }

  /// Pauses the player once no part of the card is inside the scrolling
  /// timeline's viewport; one that cannot be paused
  /// ([InlineEmbed.canPause] false) is unloaded, and the card shows its
  /// play button again.
  void _pauseWhenOutOfView() {
    // The position moves before the list lays out again: the card's place
    // is read once the frame has it.
    if (_checkScheduled) return;
    _checkScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _checkScheduled = false;
      if (mounted) _checkInView();
    });
  }

  void _checkInView() {
    final card = context.findRenderObject();
    final viewport = Scrollable.maybeOf(context)?.context.findRenderObject();
    if (card is! RenderBox || viewport is! RenderBox || !card.attached) {
      return;
    }
    final cardRect = card.localToGlobal(Offset.zero) & card.size;
    final viewportRect = viewport.localToGlobal(Offset.zero) & viewport.size;
    final inView = cardRect.overlaps(viewportRect);
    if (_inView && !inView) {
      if (!(_embed?.canPause ?? true)) {
        _scroll?.removeListener(_pauseWhenOutOfView);
        _scroll = null;
        setState(() => _player = null);
      } else {
        _player?.pause();
      }
    }
    _inView = inView;
  }

  @override
  void dispose() {
    _scroll?.removeListener(_pauseWhenOutOfView);
    _player?.pause();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final preview = widget.preview;
    final image = preview.image;
    final icon = preview.imageIsIcon;
    final embed = _embed;
    if (embed != null && embed.isStrip) return _buildStrip(context, embed);
    final width = preview.imageWidth;
    final height = preview.imageHeight;
    // Wide banners keep their shape; tall or unknown images are cropped to
    // a 1.91:1 OpenGraph card so one portrait photo cannot fill the screen.
    final aspectRatio = width != null && height != null && height > 0
        ? (width / height).clamp(1.0, 2.5)
        : 1.91;
    final title = preview.title ?? preview.description;
    final host = preview.url.host;
    final site = host.startsWith('www.') ? host.substring(4) : host;

    final footerText = Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (title != null)
          Text(
            title,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: theme.textTheme.titleSmall?.copyWith(
              color: theme.colorScheme.onSurface,
              height: 1.3,
            ),
          ),
        Text(
          site,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: theme.textTheme.bodySmall?.copyWith(
            color: theme.colorScheme.onSurfaceVariant,
          ),
        ),
      ],
    );

    final player = _player;
    Widget? media;
    if (embed != null && player != null) {
      media = AspectRatio(
        aspectRatio: embed.aspectRatio!,
        child: InlineEmbedPlayer.build(context, embed, player),
      );
    } else if (image != null && !icon) {
      media = _PreviewImage(
        key: ValueKey(image),
        uri: image,
        client: widget.client,
        heroAspectRatio: aspectRatio,
        // A video's picture holds its place, so its play button has
        // somewhere to sit while it loads or if it fails.
        keepsPlace: embed != null,
      );
    } else if (embed != null) {
      media = AspectRatio(
        aspectRatio: embed.aspectRatio!,
        child: const ColoredBox(color: Colors.black),
      );
    }
    if (embed != null && player == null && media != null) {
      media = Stack(
        alignment: Alignment.center,
        children: [
          media,
          _PlayButton(
            provider: embed.provider,
            tooltip: L10n.of(context).playVideo,
            onPressed: _play,
          ),
        ],
      );
    }

    return SizedBox(
      width: LinkPreviewCard.width,
      child: Material(
        color: theme.colorScheme.surfaceContainerHighest,
        borderRadius: widget.borderRadius,
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: _openLink,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              ?media,
              Padding(
                padding: const EdgeInsets.fromLTRB(14, 10, 14, 12),
                child: image != null && icon
                    ? Row(
                        children: [
                          _PreviewImage(
                            key: ValueKey(image),
                            uri: image,
                            client: widget.client,
                          ),
                          Expanded(child: footerText),
                        ],
                      )
                    : footerText,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// A card for an audio player ([InlineEmbed.isStrip]): before the tap, a
/// strip as tall as the provider's compact player with the artwork, the
/// title, the artist line (the page's description) and a play button; after
/// it, the player itself in the same space, so the chat does not move.
extension on _LinkPreviewCardState {
  Widget _buildStrip(BuildContext context, InlineEmbed embed) {
    final theme = Theme.of(context);
    final preview = widget.preview;
    final height = embed.height!;
    final player = _player;
    final image = preview.image;
    // Room for two lines of title beside it in a card this narrow.
    const artworkSize = 88.0;
    final title = preview.title ?? preview.description;
    final description = preview.title == null ? null : preview.description;
    final site = preview.siteName ?? preview.url.host;

    final Widget content;
    if (player != null) {
      content = InlineEmbedPlayer.build(context, embed, player);
    } else {
      content = Padding(
        padding: const EdgeInsets.all(12),
        child: Row(
          children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(8),
              child: SizedBox.square(
                dimension: artworkSize,
                child: image == null
                    ? ColoredBox(
                        color: theme.colorScheme.surfaceContainerLow,
                        child: Icon(
                          Icons.music_note_outlined,
                          color: theme.colorScheme.onSurfaceVariant,
                        ),
                      )
                    : MxcImage(
                        uri: image,
                        client: widget.client,
                        fit: BoxFit.cover,
                        width: artworkSize,
                        height: artworkSize,
                        isThumbnail: true,
                        placeholder: (_) => ColoredBox(
                          color: theme.colorScheme.surfaceContainerLow,
                        ),
                      ),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (title != null)
                    Text(
                      title,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.titleSmall?.copyWith(
                        color: theme.colorScheme.onSurface,
                        height: 1.3,
                      ),
                    ),
                  if (description != null)
                    Text(
                      description,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
                  const SizedBox(height: 4),
                  Text(
                    site,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 8),
            _PlayButton(
              provider: embed.provider,
              tooltip: L10n.of(context).play,
              onPressed: _play,
            ),
          ],
        ),
      );
    }

    return SizedBox(
      width: LinkPreviewCard.width,
      height: height,
      child: Material(
        color: theme.colorScheme.surfaceContainerHighest,
        borderRadius: widget.borderRadius,
        clipBehavior: Clip.antiAlias,
        child: player != null
            ? content
            : InkWell(onTap: _openLink, child: content),
      ),
    );
  }
}

/// The play button over a playable card's picture: YouTube's red one for a
/// YouTube video, as the approved design shows it, else a dark disc.
class _PlayButton extends StatelessWidget {
  final String provider;
  final String tooltip;
  final VoidCallback onPressed;

  const _PlayButton({
    required this.provider,
    required this.tooltip,
    required this.onPressed,
  });

  /// YouTube's brand red.
  static const _youTubeRed = Color(0xFFFF0033);

  @override
  Widget build(BuildContext context) {
    final youTube = provider == 'youtube';
    return Tooltip(
      message: tooltip,
      child: Semantics(
        button: true,
        label: tooltip,
        child: Material(
          color: youTube ? _youTubeRed : Colors.black.withAlpha(160),
          shape: youTube
              ? RoundedRectangleBorder(borderRadius: BorderRadius.circular(12))
              : const CircleBorder(),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: onPressed,
            child: SizedBox(
              width: youTube ? 62 : 56,
              height: youTube ? 44 : 56,
              child: const Icon(
                Icons.play_arrow_rounded,
                color: Colors.white,
                size: 32,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// A link preview's picture: above the footer when [heroAspectRatio] is
/// given, else a [LinkPreviewCard.iconSize] site icon before its text.
///
/// A hero asks for the thumbnail first and, when that fails, for the
/// original once. An icon asks for the original straight away: a server
/// cannot thumbnail the ICO most icons are, and the file is small. Once
/// nothing can be shown, the picture takes no space at all, unless it
/// [keepsPlace], when an empty dark frame of its shape stays.
class _PreviewImage extends StatefulWidget {
  final Uri uri;
  final Client client;
  final double? heroAspectRatio;
  final bool keepsPlace;

  const _PreviewImage({
    super.key,
    required this.uri,
    required this.client,
    this.heroAspectRatio,
    this.keepsPlace = false,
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
    final aspectRatio = widget.heroAspectRatio;
    if (_failed) {
      return widget.keepsPlace && aspectRatio != null
          ? AspectRatio(
              aspectRatio: aspectRatio,
              child: const ColoredBox(color: Colors.black),
            )
          : const SizedBox.shrink();
    }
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
        width: LinkPreviewCard.width,
        height: LinkPreviewCard.width / aspectRatio,
        isThumbnail: _thumbnail,
        placeholder: (_) => widget.keepsPlace
            ? const ColoredBox(color: Colors.black)
            : const SizedBox.shrink(),
        onError: _onError,
      ),
    );
  }
}
