// SPDX-FileCopyrightText: 2019-Present Christian Kußowski
// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:fluffychat/config/app_config.dart';
import 'package:fluffychat/config/setting_keys.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pages/chat/events/media_sending_indicator.dart';
import 'package:fluffychat/pages/chat/events/pending_media_tile.dart';
import 'package:fluffychat/utils/download_progress.dart';
import 'package:fluffychat/utils/encoded_image_size.dart';
import 'package:fluffychat/utils/file_description.dart';
import 'package:fluffychat/utils/localized_exception_extension.dart';
import 'package:fluffychat/utils/matrix_sdk_extensions/event_extension.dart';
import 'package:fluffychat/utils/media_send_progress.dart';
import 'package:fluffychat/utils/pending_media.dart';
import 'package:fluffychat/utils/platform_infos.dart';
import 'package:fluffychat/utils/url_launcher.dart';
import 'package:fluffychat/utils/video_auto_download.dart';
import 'package:fluffychat/utils/video_poster.dart';
import 'package:fluffychat/utils/video_prefetcher.dart';
import 'package:fluffychat/widgets/blur_hash.dart';
import 'package:fluffychat/widgets/download_progress_builder.dart';
import 'package:fluffychat/widgets/mxc_image.dart';
import 'package:flutter_linkify/flutter_linkify.dart';
import 'package:material_ui/material_ui.dart';
import 'package:matrix/matrix.dart';
import 'package:video_player/video_player.dart';

import '../../image_viewer/image_viewer.dart';
import '../../image_viewer/video_player.dart' as viewer;

/// The size of a video bubble showing a video of [aspectRatio] (width over
/// height): the video's own shape, no larger than [maxWidth] by [maxHeight].
/// Extreme shapes are clamped so a bubble never becomes a sliver; the video
/// is then cropped to fill it. Without an aspect ratio the bubble is 16:9.
Size videoBubbleSize(
  double? aspectRatio, {
  double maxWidth = 280,
  double maxHeight = 320,
}) {
  final ratio =
      (aspectRatio == null || !aspectRatio.isFinite || aspectRatio <= 0
              ? 16 / 9
              : aspectRatio)
          .clamp(minAspectRatio, maxAspectRatio);
  var width = maxWidth;
  var height = width / ratio;
  if (height > maxHeight) {
    height = maxHeight;
    width = height * ratio;
  }
  return Size(width, height);
}

/// The narrowest and widest shapes a video bubble takes.
const minAspectRatio = 9 / 21;
const maxAspectRatio = 21 / 9;

/// The shape of [event]'s video as its event states it: the thumbnail's size
/// first, since a thumbnail is a frame as it is shown, then the video's own
/// `w` and `h`. Phones record portrait video as landscape frames plus a
/// rotation, and some clients report those raw frame sizes, which the
/// thumbnail does not have.
double? sentVideoAspectRatio(Event event) {
  double? ratio(Map<String, Object?> info) {
    final w = info.tryGet<int>('w');
    final h = info.tryGet<int>('h');
    if (w == null || h == null || w <= 0 || h <= 0) return null;
    return w / h;
  }

  return ratio(event.thumbnailInfoMap) ??
      ratio(event.infoMap) ??
      bridgeMediaHint(event)?.aspectRatio;
}

/// What the Google Messages bridge's debug data says of [event]'s media: its
/// shape and a small JPEG of it. The bridge's edit that brings the video of
/// a placeholder has no thumbnail, size or blur hash in its `info`, but
/// carries the same debug data the placeholder had, so the bubble can keep
/// the shape and the picture the pending tile showed.
GmessagesMediaContent? bridgeMediaHint(Event event) {
  final data = event.content.tryGet<String>(PendingMedia.rawDebugDataKey);
  return data == null ? null : GmessagesMediaContent.find(data, event.body);
}

/// Whether [event]'s thumbnail must be read to learn the video's shape: it
/// has one, but its info gives no size, so the event's `w` and `h` are all
/// that is left, and those may be the raw landscape frame size of a portrait
/// clip.
bool needsThumbnailMeasure(Event event) {
  if (!event.hasThumbnail) return false;
  final info = event.thumbnailInfoMap;
  final w = info.tryGet<int>('w');
  final h = info.tryGet<int>('h');
  return w == null || h == null || w <= 0 || h <= 0;
}

/// The shape of [event]'s thumbnail image, read from the image itself.
Future<double?> measureVideoThumbnail(Event event) async {
  final file = await event.downloadAndDecryptAttachment(getThumbnail: true);
  final size = await encodedImageSize(file.bytes);
  return size == null ? null : size.width / size.height;
}

/// A video in the timeline, in a bubble of the video's own shape. Its
/// poster frame shows until it plays. Where video playback is supported and
/// [playInline] is set, the centre button plays and pauses the video in
/// place, the corner button mutes it, and a tap anywhere else opens the full
/// screen viewer at the same position. Without [playInline] any tap opens
/// the viewer. Where playback is unsupported a tap saves the file. While the
/// video downloads for a play or a save, the centre button is a ring filling
/// with the download's progress.
class EventVideoPlayer extends StatefulWidget {
  final Event event;
  final Timeline? timeline;
  final Color? textColor;
  final Color? linkColor;

  /// Whether the video plays inside the message. Set for messages in the
  /// chat timeline.
  final bool playInline;

  /// The bubble's corners; all [AppConfig.borderRadius] where null.
  final BorderRadius? borderRadius;

  /// Makes the player for this video. Defaults to downloading the file;
  /// tests pass a fake.
  final Future<VideoPlayerController> Function(
    Event event,
    void Function(double? progress) onProgress,
  )?
  loadController;

  /// Reads the shape of this video's thumbnail from the image itself.
  /// Defaults to downloading the thumbnail; tests pass a fake.
  final Future<double?> Function(Event event)? measureThumbnail;

  /// Claims this video's background download and poster. Defaults to
  /// [VideoPrefetcher.shared]; tests pass a fake.
  final VideoPrefetch Function(Event event)? prefetch;

  /// Reads the shape of a poster frame. Defaults to reading its header;
  /// tests pass a fake.
  final Future<double?> Function(Uint8List poster)? measurePoster;

  const EventVideoPlayer(
    this.event, {
    this.timeline,
    this.textColor,
    this.linkColor,
    this.playInline = false,
    this.borderRadius,
    this.loadController,
    this.measureThumbnail,
    this.prefetch,
    this.measurePoster,
    super.key,
  });

  @override
  State<EventVideoPlayer> createState() => _EventVideoPlayerState();
}

class _EventVideoPlayerState extends State<EventVideoPlayer> {
  static const String fallbackBlurHash = 'L5H2EC=PM+yV0g-mq.wG9c010J}I';

  /// The shape of each video once its thumbnail image or its player has
  /// measured it, so a bubble built again later starts at the right size.
  static final _measuredAspectRatios = <String, double>{};

  /// Whether inline videos play without sound. A choice made on one video
  /// carries over to the next one played in this session.
  static bool _muted = false;

  VideoPlayerController? _controller;
  bool _loading = false;
  double? _downloadProgress;
  bool _controlsVisible = true;
  Timer? _hideControlsTimer;

  VideoPrefetch? _prefetch;

  /// The still cut from the video file when the event has no thumbnail.
  Uint8List? _poster;

  Event get event => widget.event;

  bool get _inline => widget.playInline && PlatformInfos.supportsVideoPlayer;

  @override
  void initState() {
    super.initState();
    _measureThumbnail();
    _startPrefetch();
  }

  @override
  void didUpdateWidget(EventVideoPlayer oldWidget) {
    super.didUpdateWidget(oldWidget);
    final old = oldWidget.event;
    if (old.eventId != event.eventId ||
        old.status.isSynced != event.status.isSynced) {
      _prefetch?.cancel();
      _prefetch = null;
      _poster = null;
      _startPrefetch();
    }
  }

  /// Has the video downloaded in the background (per the auto-download
  /// setting), so it plays at once, and has a still cut from it when it came
  /// without a thumbnail. The still's shape, which is the video's shape as
  /// shown, then replaces the guess the bubble was sized by.
  void _startPrefetch() {
    if (!event.status.isSynced) return;
    final request =
        widget.prefetch ??
        (VideoPrefetcher.isSupported ? VideoPrefetcher.shared.request : null);
    if (request == null) return;
    if (videoNeedsPoster(event)) _poster = VideoPoster.cached(event);
    final poster = _poster;
    if (poster != null) unawaited(_adoptPoster(event, poster));
    final prefetch = request(event);
    _prefetch = prefetch;
    prefetch.poster.then(
      (bytes) async {
        if (!mounted || _prefetch != prefetch || bytes == null) return;
        await _adoptPoster(event, bytes);
      },
      onError: (Object e, StackTrace s) {
        Logs().d('Unable to prefetch a video', e, s);
      },
    );
  }

  Future<void> _adoptPoster(Event forEvent, Uint8List bytes) async {
    final ratio = await (widget.measurePoster ?? _posterAspectRatio)(bytes);
    if (!mounted || forEvent.eventId != event.eventId) return;
    if (ratio != null && ratio.isFinite && ratio > 0) {
      _measuredAspectRatios[event.eventId] = ratio;
    }
    setState(() => _poster = bytes);
  }

  static Future<double?> _posterAspectRatio(Uint8List bytes) async {
    final size = await encodedImageSize(bytes);
    return size == null ? null : size.width / size.height;
  }

  /// Learns the shape from the thumbnail image when the event does not give
  /// it, as long as thumbnails are shown, since that downloads the thumbnail.
  Future<void> _measureThumbnail() async {
    if (_measuredAspectRatios.containsKey(event.eventId) ||
        !AppSettings.showThumbnailsInTimeline.value ||
        !needsThumbnailMeasure(event)) {
      return;
    }
    try {
      final measure = widget.measureThumbnail ?? measureVideoThumbnail;
      final ratio = await measure(event);
      if (ratio == null || !ratio.isFinite || ratio <= 0) return;
      // A measurement by the player is the better one; keep it if it came
      // first.
      _measuredAspectRatios.putIfAbsent(event.eventId, () => ratio);
      if (mounted) setState(() {});
    } catch (e, s) {
      Logs().d('Unable to measure a video thumbnail', e, s);
    }
  }

  @override
  void dispose() {
    _prefetch?.cancel();
    _hideControlsTimer?.cancel();
    _controller?.removeListener(_onControllerChanged);
    _controller?.dispose();
    super.dispose();
  }

  double? get _aspectRatio =>
      _measuredAspectRatios[event.eventId] ?? sentVideoAspectRatio(event);

  Future<void> _loadAndPlay() async {
    if (_loading) return;
    setState(() {
      _loading = true;
      _playFailed = false;
    });
    try {
      final load = widget.loadController ?? viewer.videoControllerForEvent;
      final controller = await load(event, (progress) {
        if (mounted) setState(() => _downloadProgress = progress);
      });
      if (!mounted) {
        controller.dispose();
        return;
      }
      await controller.setVolume(_muted ? 0 : 1);
      final value = controller.value;
      if (value.size.width > 0 && value.size.height > 0) {
        final quarterTurns = value.rotationCorrection ~/ 90;
        _measuredAspectRatios[event.eventId] = quarterTurns.isOdd
            ? value.size.height / value.size.width
            : value.size.width / value.size.height;
      }
      controller.addListener(_onControllerChanged);
      setState(() {
        _controller = controller;
        _loading = false;
        _downloadProgress = null;
      });
      await controller.play();
      _scheduleHideControls();
    } on IOException catch (e) {
      if (!mounted) return;
      setState(() => _loading = false);
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(e.toLocalizedString(context))));
    } catch (e, s) {
      if (!mounted) return;
      // A player that cannot start or breaks while playing (a decoder
      // another transcode holds, an unsupported stream) is not a bug to
      // report: the poster stays with a note to try again.
      Logs().w('The video player failed', e, s);
      setState(() {
        _loading = false;
        _playFailed = true;
      });
    }
  }

  /// Whether the last attempt to play failed, which shows the retry note
  /// over the poster.
  bool _playFailed = false;

  bool _wasPlaying = false;

  void _onControllerChanged() {
    final controller = _controller;
    if (controller != null && controller.value.hasError) {
      // The player broke after it started.
      Logs().w('The video player broke: ${controller.value.errorDescription}');
      controller.removeListener(_onControllerChanged);
      unawaited(controller.dispose());
      if (mounted) {
        setState(() {
          _controller = null;
          _playFailed = true;
        });
      }
      return;
    }
    final playing = _controller?.value.isPlaying ?? false;
    if (playing == _wasPlaying) return;
    _wasPlaying = playing;
    if (!playing) {
      // Paused or finished: bring the controls back for the next tap.
      _hideControlsTimer?.cancel();
      if (mounted) setState(() => _controlsVisible = true);
    }
  }

  void _scheduleHideControls() {
    _hideControlsTimer?.cancel();
    _hideControlsTimer = Timer(const Duration(seconds: 2), () {
      if (mounted && (_controller?.value.isPlaying ?? false)) {
        setState(() => _controlsVisible = false);
      }
    });
  }

  bool get _finished {
    final value = _controller?.value;
    if (value == null || value.isPlaying) return false;
    return value.isCompleted ||
        (value.duration > Duration.zero && value.position >= value.duration);
  }

  Future<void> _togglePlay() async {
    final controller = _controller;
    if (controller == null) return _loadAndPlay();
    if (controller.value.isPlaying) {
      await controller.pause();
      setState(() => _controlsVisible = true);
      return;
    }
    if (_finished) await controller.seekTo(Duration.zero);
    await controller.play();
    setState(() => _controlsVisible = true);
    _scheduleHideControls();
  }

  Future<void> _toggleMute() async {
    setState(() => _muted = !_muted);
    await _controller?.setVolume(_muted ? 0 : 1);
    if (_controller?.value.isPlaying ?? false) _scheduleHideControls();
  }

  /// Whether this device is still sending the video, compressing it or
  /// uploading it. The message has no file to download until the server has
  /// it, so the viewer would only show a blur.
  bool get _sending => event.status == EventStatus.sending;

  Future<void> _openFullScreen() async {
    if (_sending) return;
    if (!PlatformInfos.supportsVideoPlayer) {
      event.saveFileWithProgress(context);
      return;
    }
    final controller = _controller;
    final position = controller?.value.position;
    if (controller != null && controller.value.isPlaying) {
      await controller.pause();
    }
    if (!mounted) return;
    await showImageViewer(
      context,
      event,
      timeline: widget.timeline,
      videoStartPosition: _finished ? null : position,
    );
  }

  String _formatDuration(Duration duration) =>
      '${duration.inMinutes.toString().padLeft(2, '0')}:'
      '${(duration.inSeconds % 60).toString().padLeft(2, '0')}';

  @override
  Widget build(BuildContext context) {
    final textColor = widget.textColor;
    final linkColor = widget.linkColor;
    final fileDescription = event.fileDescription;
    final size = videoBubbleSize(_aspectRatio);
    final borderRadius =
        widget.borderRadius ?? BorderRadius.circular(AppConfig.borderRadius);

    return Column(
      mainAxisSize: .min,
      spacing: 8,
      children: [
        Material(
          color: Colors.black,
          borderRadius: borderRadius,
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: _sending ? null : _openFullScreen,
            // The bubble moves to the video's real shape when that becomes
            // known (a poster was cut, or the video was opened), not with a
            // jump.
            child: AnimatedSize(
              duration: const Duration(milliseconds: 250),
              curve: Curves.easeOutCubic,
              child: SizedBox.fromSize(
                size: size,
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    Hero(
                      tag: event.eventId,
                      child: _VideoPoster(
                        event: event,
                        size: size,
                        poster: _poster,
                      ),
                    ),
                    if (_controller case final controller?)
                      _VideoFrame(controller: controller),
                    _buildControls(context),
                    if (_playFailed) _RetryNote(onRetry: _loadAndPlay),
                    if (!event.status.isSynced)
                      MediaSendingIndicator(event: event),
                  ],
                ),
              ),
            ),
          ),
        ),
        if (fileDescription != null && textColor != null && linkColor != null)
          SizedBox(
            width: size.width,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
              child: Linkify(
                text: fileDescription,
                textScaleFactor: MediaQuery.textScalerOf(context).scale(1),
                style: TextStyle(
                  color: textColor,
                  fontSize: AppConfig.messageFontSize,
                ),
                options: const LinkifyOptions(humanize: false),
                linkStyle: TextStyle(
                  color: linkColor,
                  fontSize: AppConfig.messageFontSize,
                  decoration: TextDecoration.underline,
                  decorationColor: linkColor,
                ),
                onOpen: (url) => UrlLauncher(context, url.url).launchUrl(),
              ),
            ),
          ),
      ],
    );
  }

  Widget _buildControls(BuildContext context) {
    final l10n = L10n.of(context);
    final controller = _controller;
    final durationMs = event.infoMap.tryGet<int>('duration');
    final sentDuration = durationMs == null
        ? null
        : Duration(milliseconds: durationMs);

    if (!_inline) {
      return Stack(
        children: [
          Center(
            child: _HiddenWhileCompressing(
              event: event,
              child: _SavingRing(
                event: event,
                child: _RoundButton(
                  icon: PlatformInfos.supportsVideoPlayer
                      ? Icons.play_arrow_rounded
                      : Icons.file_download_outlined,
                  tooltip: PlatformInfos.supportsVideoPlayer
                      ? l10n.playVideo
                      : l10n.downloadFile,
                  onPressed: _openFullScreen,
                ),
              ),
            ),
          ),
          if (sentDuration != null)
            _DurationLabel(text: _formatDuration(sentDuration)),
        ],
      );
    }

    if (controller == null) return _inlineControls(context, null, sentDuration);
    return ValueListenableBuilder<VideoPlayerValue>(
      valueListenable: controller,
      builder: (context, value, _) =>
          _inlineControls(context, value, sentDuration),
    );
  }

  Widget _inlineControls(
    BuildContext context,
    VideoPlayerValue? value,
    Duration? sentDuration,
  ) {
    final l10n = L10n.of(context);
    final playing = value?.isPlaying ?? false;
    final duration = value != null && value.duration > Duration.zero
        ? value.duration
        : sentDuration;
    final position = value?.position ?? Duration.zero;
    final showControls = _controlsVisible || !playing;
    final IconData icon;
    final String tooltip;
    if (playing) {
      icon = Icons.pause_rounded;
      tooltip = l10n.pauseVideo;
    } else if (_finished) {
      icon = Icons.replay_rounded;
      tooltip = l10n.replayVideo;
    } else {
      icon = Icons.play_arrow_rounded;
      tooltip = l10n.playVideo;
    }
    return Stack(
      children: [
        Center(
          child: _HiddenWhileCompressing(
            event: event,
            child: AnimatedOpacity(
              opacity: showControls ? 1 : 0,
              duration: const Duration(milliseconds: 200),
              child: _loading
                  ? _LoadingButton(progress: _downloadProgress)
                  : _SavingRing(
                      event: event,
                      child: _RoundButton(
                        icon: icon,
                        tooltip: tooltip,
                        onPressed: _togglePlay,
                      ),
                    ),
            ),
          ),
        ),
        Positioned(
          top: 6,
          right: 6,
          child: _RoundButton(
            icon: _muted ? Icons.volume_off_rounded : Icons.volume_up_rounded,
            tooltip: _muted ? l10n.unmute : l10n.mute,
            onPressed: _toggleMute,
            small: true,
          ),
        ),
        if (duration != null)
          _DurationLabel(
            text: _formatDuration(
              value != null && (playing || position > Duration.zero)
                  ? duration - position
                  : duration,
            ),
          ),
        if (value != null && duration != null && duration > Duration.zero)
          Positioned(
            left: 0,
            right: 0,
            bottom: 0,
            child: LinearProgressIndicator(
              value: (position.inMilliseconds / duration.inMilliseconds).clamp(
                0.0,
                1.0,
              ),
              minHeight: 3,
              color: Colors.white,
              backgroundColor: Colors.white24,
            ),
          ),
      ],
    );
  }
}

/// Hides [child], the play button, while [event]'s video is compressed
/// before it sends: the sending ring ([MediaSendingIndicator]) sits in the
/// middle of the picture then.
class _HiddenWhileCompressing extends StatelessWidget {
  final Event event;
  final Widget child;

  const _HiddenWhileCompressing({required this.event, required this.child});

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: MediaSendProgress.changes,
    builder: (context, _) =>
        MediaSendProgress.progressOf(event.transactionId ?? event.eventId) ==
            null
        ? child
        : const SizedBox.shrink(),
  );
}

/// The still shown until the video plays: the sent thumbnail (or, while
/// this device sends the video, the poster frame it primed), a frame cut
/// from the video's file (see VideoPrefetcher) once there is one, and until
/// then the picture the Google Messages bridge sent in its debug data
/// ([bridgeMediaHint]), blurred, or the blur hash.
class _VideoPoster extends StatelessWidget {
  final Event event;
  final Size size;

  /// The still cut from the video's file, once there is one.
  final Uint8List? poster;

  const _VideoPoster({required this.event, required this.size, this.poster});

  @override
  Widget build(BuildContext context) {
    final blurHash = event.infoMap.tryGet<String>('xyz.amorgan.blurhash');
    final bridgePreview = blurHash == null
        ? bridgeMediaHint(event)?.preview
        : null;
    // The generic blur hash shows only for a video that has nothing of its
    // own to show: a sent blur hash or the bridge's picture comes first.
    final placeholder = bridgePreview != null
        // Blurred as the pending tile blurs it, so the video's arrival
        // continues the tile's picture.
        ? ClipRect(
            child: ImageFiltered(
              imageFilter: ui.ImageFilter.blur(
                sigmaX: PendingMediaTile.previewBlurSigma,
                sigmaY: PendingMediaTile.previewBlurSigma,
                tileMode: TileMode.clamp,
              ),
              child: Image.memory(
                bridgePreview,
                width: size.width,
                height: size.height,
                fit: BoxFit.cover,
                filterQuality: FilterQuality.medium,
                gaplessPlayback: true,
                errorBuilder: (_, _, _) => const SizedBox.shrink(),
              ),
            ),
          )
        : BlurHash(
            blurhash: blurHash ?? _EventVideoPlayerState.fallbackBlurHash,
            width: size.width,
            height: size.height,
            fit: BoxFit.cover,
          );
    if (!AppSettings.showThumbnailsInTimeline.value) return placeholder;
    final cacheKey = event.transactionId ?? event.eventId;
    // A video this device is sending has its poster frame primed under the
    // transaction ID (see primeLocalMediaPreview), so it shows from the
    // first frame and stays put when the uploaded thumbnail is added.
    if (event.hasThumbnail || MxcImage.isCached(event.room.id, cacheKey)) {
      return MxcImage(
        event: event,
        cacheKey: cacheKey,
        cacheName: event.room.id,
        isThumbnail: true,
        width: size.width,
        height: size.height,
        fit: BoxFit.cover,
        placeholder: (_) => placeholder,
      );
    }
    // The blur stays until the frame exists, then gives way to it.
    final frame = poster;
    return AnimatedSwitcher(
      duration: const Duration(milliseconds: 300),
      layoutBuilder: (current, previous) =>
          Stack(fit: StackFit.expand, children: [...previous, ?current]),
      child: frame == null
          ? KeyedSubtree(key: const ValueKey('placeholder'), child: placeholder)
          : Image.memory(
              frame,
              key: const ValueKey('poster'),
              width: size.width,
              height: size.height,
              fit: BoxFit.cover,
              gaplessPlayback: true,
              // Posters are full-size frames; decode them at the size they
              // are shown.
              cacheWidth: (size.width * MediaQuery.devicePixelRatioOf(context))
                  .round(),
              errorBuilder: (_, _, _) => placeholder,
            ),
    );
  }
}

/// The playing video, filling the bubble edge to edge. The bubble already
/// has the video's shape, so cropping only trims a clamped extreme shape.
class _VideoFrame extends StatelessWidget {
  final VideoPlayerController controller;

  const _VideoFrame({required this.controller});

  @override
  Widget build(BuildContext context) {
    final value = controller.value;
    final quarterTurns = value.rotationCorrection ~/ 90;
    final frame = quarterTurns.isOdd ? value.size.flipped : value.size;
    if (frame.isEmpty) return const SizedBox.shrink();
    return FittedBox(
      fit: BoxFit.cover,
      clipBehavior: Clip.hardEdge,
      child: SizedBox.fromSize(size: frame, child: VideoPlayer(controller)),
    );
  }
}

class _RoundButton extends StatelessWidget {
  final IconData icon;
  final String tooltip;
  final VoidCallback onPressed;
  final bool small;

  const _RoundButton({
    required this.icon,
    required this.tooltip,
    required this.onPressed,
    this.small = false,
  });

  @override
  Widget build(BuildContext context) => IconButton(
    onPressed: onPressed,
    tooltip: tooltip,
    iconSize: small ? 18 : 32,
    padding: EdgeInsets.all(small ? 6 : 10),
    constraints: const BoxConstraints(),
    style: IconButton.styleFrom(
      backgroundColor: Colors.black.withAlpha(110),
      foregroundColor: Colors.white,
    ),
    icon: Icon(icon),
  );
}

class _LoadingButton extends StatelessWidget {
  final double? progress;

  const _LoadingButton({required this.progress});

  @override
  Widget build(BuildContext context) {
    final progress = this.progress;
    return Semantics(
      container: true,
      excludeSemantics: true,
      label: L10n.of(context).downloadFile,
      value: progress == null ? null : '${(progress * 100).round()}%',
      child: Container(
        width: 52,
        height: 52,
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: Colors.black.withAlpha(110),
          shape: BoxShape.circle,
        ),
        child: CircularProgressIndicator(
          value: progress,
          strokeWidth: 3,
          color: Colors.white,
        ),
      ),
    );
  }
}

/// [child], the video's play button, or the download ring in its place while
/// the user saves the video from a menu, which has no icon of its own to
/// show the progress on.
class _SavingRing extends StatelessWidget {
  final Event event;
  final Widget child;

  const _SavingRing({required this.event, required this.child});

  @override
  Widget build(BuildContext context) => DownloadProgressBuilder(
    downloadKey: DownloadProgressHub.saveKey(event),
    builder: (context, progress) =>
        progress == null ? child : _LoadingButton(progress: progress.fraction),
  );
}

class _DurationLabel extends StatelessWidget {
  final String text;

  const _DurationLabel({required this.text});

  @override
  Widget build(BuildContext context) => Positioned(
    left: 8,
    bottom: 8,
    child: IgnorePointer(
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
        decoration: BoxDecoration(
          color: Colors.black.withAlpha(110),
          borderRadius: BorderRadius.circular(8),
        ),
        child: Text(
          text,
          style: const TextStyle(color: Colors.white, fontSize: 12),
        ),
      ),
    ),
  );
}

/// Over the poster of a video that could not play: tapping it tries again.
class _RetryNote extends StatelessWidget {
  final VoidCallback onRetry;

  const _RetryNote({required this.onRetry});

  @override
  Widget build(BuildContext context) => Positioned.fill(
    child: Material(
      color: Colors.black54,
      child: InkWell(
        onTap: onRetry,
        child: Center(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Text(
              L10n.of(context).cantPlayVideoNow,
              textAlign: TextAlign.center,
              style: const TextStyle(color: Colors.white, fontSize: 14),
            ),
          ),
        ),
      ),
    ),
  );
}
