// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';
import 'dart:ui' as ui;

import 'package:fluffychat/config/themes.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pages/chat/events/image_bubble.dart';
import 'package:fluffychat/pages/chat/events/media_sending_indicator.dart';
import 'package:fluffychat/pages/chat/events/video_player.dart';
import 'package:fluffychat/utils/pending_media.dart';
import 'package:material_ui/material_ui.dart';
import 'package:matrix/matrix.dart';

/// The shape a photo or video the bridge has announced takes before it
/// arrives: its own when the bridge's data gives it ([PendingMedia.aspectRatio]),
/// else 4:3, sized the way the media's own bubble will be.
Size pendingMediaTileSize(PendingMedia media) {
  final ratio = media.aspectRatio ?? 4 / 3;
  return media.kind == PendingMediaKind.video
      ? videoBubbleSize(ratio)
      : imageBubbleSize(ratio);
}

/// The tile shown for a photo or video the Google Messages bridge has not
/// delivered yet ([PendingMedia]), in place of its "Waiting for attachment"
/// notice.
///
/// While pending it shows the media's low-resolution preview, blurred,
/// when the bridge sent one that decodes, else a plain surface with a photo
/// or video glyph (the blurred preview already reads as the picture, so it
/// carries no glyph); the progress ring the user's own uploads show
/// ([MediaProgressDisc]) sits in the bottom-right corner. When the
/// attachment failed to transfer, the glyph turns to its broken form in
/// the error colour and a line under the tile says so.
class PendingMediaTile extends StatelessWidget {
  final PendingMedia media;
  final BorderRadius borderRadius;

  const PendingMediaTile({
    required this.media,
    required this.borderRadius,
    super.key,
  });

  /// The blur over the preview. The bridge's previews are about 60 pixels
  /// across and drawn several times larger, so this has to be strong
  /// enough to hide their blocks.
  static const double previewBlurSigma = 12;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final l10n = L10n.of(context);
    final size = pendingMediaTileSize(media);
    final failed = media.state == PendingMediaState.failed;

    final surface = ColoredBox(
      color: scheme.surfaceContainerHigh,
      child: Center(
        child: Icon(
          switch ((media.kind, failed)) {
            (PendingMediaKind.video, false) => Icons.videocam_outlined,
            (PendingMediaKind.video, true) => Icons.videocam_off_outlined,
            (PendingMediaKind.image, false) => Icons.image_outlined,
            (PendingMediaKind.image, true) => Icons.broken_image_outlined,
            (PendingMediaKind.file, false) => Icons.insert_drive_file_outlined,
            (PendingMediaKind.file, true) => Icons.error_outline,
          },
          size: 32,
          color: failed ? scheme.error : scheme.onSurfaceVariant,
        ),
      ),
    );

    final preview = media.preview;
    // The plain tile stays underneath, so a preview still decoding, or one
    // that does not decode at all, leaves it showing.
    final background = preview == null || failed
        ? surface
        : Stack(
            fit: StackFit.expand,
            children: [
              surface,
              ClipRect(
                child: ImageFiltered(
                  imageFilter: ui.ImageFilter.blur(
                    sigmaX: previewBlurSigma,
                    sigmaY: previewBlurSigma,
                    tileMode: TileMode.clamp,
                  ),
                  child: Image.memory(
                    preview,
                    width: size.width,
                    height: size.height,
                    fit: BoxFit.cover,
                    filterQuality: FilterQuality.medium,
                    gaplessPlayback: true,
                    errorBuilder: (_, _, _) => const SizedBox.shrink(),
                  ),
                ),
              ),
            ],
          );

    final label = failed
        ? media.notArrivedText(l10n)
        : l10n.waitingForAttachment;

    return Semantics(
      label: label,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Material(
            color: Colors.transparent,
            clipBehavior: Clip.hardEdge,
            shape: RoundedRectangleBorder(
              borderRadius: borderRadius,
              side: BorderSide(color: theme.dividerColor),
            ),
            child: SizedBox.fromSize(
              size: size,
              child: Stack(
                fit: StackFit.expand,
                children: [
                  background,
                  if (!failed)
                    const Positioned(
                      right: MediaSendingIndicator.inset,
                      bottom: MediaSendingIndicator.inset,
                      child: MediaProgressDisc(),
                    ),
                ],
              ),
            ),
          ),
          if (failed)
            Padding(
              padding: const EdgeInsets.only(top: 4, left: 8),
              child: Text(
                label,
                style: TextStyle(fontSize: 12, color: scheme.error),
              ),
            ),
        ],
      ),
    );
  }
}

/// Swaps a pending media tile for the media the bridge's edit brings, with
/// the tile cross-fading out and the bubble growing or shrinking from the
/// tile's shape to the media's, on Seam's standard motion
/// ([FluffyThemes.animationDuration], [FluffyThemes.animationCurve]).
class PendingMediaSwitcher extends StatelessWidget {
  final Widget child;

  /// Whether [child] is the pending tile; the switch from true to false
  /// plays the swap.
  final bool pending;

  const PendingMediaSwitcher({
    required this.child,
    required this.pending,
    super.key,
  });

  @override
  Widget build(BuildContext context) {
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    final duration = reduceMotion
        ? Duration.zero
        : FluffyThemes.animationDuration;
    return AnimatedSize(
      duration: duration,
      curve: FluffyThemes.animationCurve,
      alignment: Alignment.topLeft,
      child: AnimatedSwitcher(
        duration: duration,
        switchInCurve: FluffyThemes.animationCurve,
        switchOutCurve: FluffyThemes.animationCurve,
        layoutBuilder: (current, previous) => Stack(
          alignment: Alignment.topLeft,
          children: [...previous, ?current],
        ),
        child: KeyedSubtree(
          key: ValueKey(pending ? 'pending' : 'media'),
          child: child,
        ),
      ),
    );
  }
}

/// Builds [builder] again at the moment [event], a bridge's placeholder for
/// an attachment, has waited the [PendingMedia.timeout], so the message on
/// screen then switches to showing it as not arrived without a reload.
///
/// A timer set for the time left does this, and only while the placeholder
/// is still pending: the displayed form of [event] on [timeline], with any
/// edit applied, is what is checked. Anything else builds once, as it
/// would without this widget.
class PendingTimeoutBuilder extends StatefulWidget {
  final Event event;
  final Timeline timeline;
  final Widget Function() builder;

  const PendingTimeoutBuilder({
    required this.event,
    required this.timeline,
    required this.builder,
    super.key,
  });

  @override
  State<PendingTimeoutBuilder> createState() => _PendingTimeoutBuilderState();
}

class _PendingTimeoutBuilderState extends State<PendingTimeoutBuilder> {
  Timer? _timer;

  /// Added to the time left, so the clock reads past the deadline when the
  /// timer fires rather than just before it.
  static const _slack = Duration(milliseconds: 50);

  @override
  void initState() {
    super.initState();
    _schedule();
  }

  @override
  void didUpdateWidget(PendingTimeoutBuilder oldWidget) {
    super.didUpdateWidget(oldWidget);
    _schedule();
  }

  void _schedule() {
    _timer?.cancel();
    _timer = null;
    final media = PendingMedia.of(
      widget.event.getDisplayEvent(widget.timeline),
    );
    if (media == null) return;
    final now = DateTime.now();
    if (media.isTimedOut(now)) return;
    _timer = Timer(media.timeLeft(now) + _slack, () {
      if (!mounted) return;
      setState(() {});
      // A timer that fires before the clock reaches the deadline, as one
      // does when the clock has been set back, is set again.
      _schedule();
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.builder();
}
