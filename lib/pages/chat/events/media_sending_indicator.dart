// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/utils/media_send_progress.dart';
import 'package:material_ui/material_ui.dart';
import 'package:matrix/matrix.dart';

/// The upload mark on a photo or video this device is sending: a white
/// circular progress indicator on a small dark disc in the media's
/// bottom-right corner, over the picture itself, which stays sharp and
/// undimmed. It follows Google Messages, which shows its ring there while
/// an attachment uploads.
///
/// The ring is indeterminate because `Room.sendFileEvent` reports no upload
/// progress. Google's ring carries a cancel glyph; this one has none,
/// because the SDK cannot stop an upload once it has started.
///
/// While the media is first made small enough for its chat (see
/// [MediaSendProgress]) it is the same ring, centred on the picture, filling
/// with the percentage inside and a "Compressing" label under it; it then
/// goes back to the corner as the upload ring.
///
/// It appears only after [delay], so a quick upload never flashes it, and
/// scales in and out unless the platform asks for reduced motion. Place it
/// in a [Stack] over the media.
class MediaSendingIndicator extends StatefulWidget {
  final Event event;

  /// How long a send runs before the ring shows.
  final Duration delay;

  const MediaSendingIndicator({
    required this.event,
    this.delay = const Duration(milliseconds: 300),
    super.key,
  });

  /// The disc's diameter.
  static const double size = 36;

  /// The disc's diameter while the media compresses, large enough for the
  /// percentage inside.
  static const double compressingSize = 52;

  /// Its inset from the media's bottom and right edges.
  static const double inset = 8;

  @override
  State<MediaSendingIndicator> createState() => _MediaSendingIndicatorState();
}

class _MediaSendingIndicatorState extends State<MediaSendingIndicator> {
  bool _delayPassed = false;

  @override
  void initState() {
    super.initState();
    Future.delayed(widget.delay, () {
      if (mounted) setState(() => _delayPassed = true);
    });
  }

  @override
  Widget build(BuildContext context) {
    final sending = widget.event.status == EventStatus.sending;
    final visible = sending && _delayPassed;
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    final l10n = L10n.of(context);
    final duration = reduceMotion
        ? Duration.zero
        : const Duration(milliseconds: 200);
    return ListenableBuilder(
      listenable: MediaSendProgress.changes,
      builder: (context, _) {
        final compressing = MediaSendProgress.progressOf(
          widget.event.transactionId ?? widget.event.eventId,
        );
        final disc = compressing == null
            ? const MediaProgressDisc()
            : MediaProgressDisc(
                progress: compressing,
                size: MediaSendingIndicator.compressingSize,
              );
        final scaled = AnimatedScale(
          scale: visible ? 1 : 0,
          duration: duration,
          curve: visible ? Curves.easeOutBack : Curves.easeIn,
          child: Semantics(
            label: compressing == null
                ? l10n.sending
                : '${l10n.compressingMedia} ${(compressing * 100).round()}%',
            child: compressing == null
                ? disc
                : Column(
                    mainAxisSize: MainAxisSize.min,
                    spacing: 6,
                    children: [disc, _CompressingLabel(l10n.compressingMedia)],
                  ),
          ),
        );
        if (compressing != null) {
          return Positioned.fill(
            child: IgnorePointer(child: Center(child: scaled)),
          );
        }
        return Positioned(
          right: MediaSendingIndicator.inset,
          bottom: MediaSendingIndicator.inset,
          child: IgnorePointer(child: scaled),
        );
      },
    );
  }
}

/// The "Compressing" pill under the ring: white text on the ring's dark.
class _CompressingLabel extends StatelessWidget {
  final String text;

  const _CompressingLabel(this.text);

  @override
  Widget build(BuildContext context) => DecoratedBox(
    decoration: BoxDecoration(
      color: Colors.black.withAlpha(110),
      borderRadius: BorderRadius.circular(12),
    ),
    child: Padding(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
      child: Text(
        text,
        style: const TextStyle(color: Colors.white, fontSize: 12),
      ),
    ),
  );
}

/// The ring [MediaSendingIndicator] shows: a white indeterminate circular
/// progress indicator on a [MediaSendingIndicator.size] dark disc, legible
/// on any picture. The pending tile of an incoming attachment shows it too,
/// and so does a file message while it downloads.
///
/// With a [progress] (0 to 1) the ring is determinate; from [percentMinSize]
/// up it shows the percentage inside, and a smaller ring shows none, since
/// the figure would touch the ring. [size] is its diameter.
class MediaProgressDisc extends StatelessWidget {
  final double? progress;
  final double size;

  /// The smallest diameter that has room for the percentage.
  static const double percentMinSize = 48;

  const MediaProgressDisc({
    this.progress,
    this.size = MediaSendingIndicator.size,
    super.key,
  });

  @override
  Widget build(BuildContext context) {
    final progress = this.progress;
    return Container(
      width: size,
      height: size,
      padding: const EdgeInsets.all(6),
      decoration: BoxDecoration(
        color: Colors.black.withAlpha(110),
        shape: BoxShape.circle,
      ),
      child: Stack(
        alignment: Alignment.center,
        children: [
          Positioned.fill(
            child: CircularProgressIndicator(
              value: progress,
              strokeWidth: 2.5,
              color: Colors.white,
              backgroundColor: Colors.white24,
            ),
          ),
          if (progress != null && size >= percentMinSize)
            Text(
              '${(progress * 100).round()}%',
              style: const TextStyle(
                color: Colors.white,
                fontSize: 11,
                fontFeatures: [FontFeature.tabularFigures()],
              ),
            ),
        ],
      ),
    );
  }
}
