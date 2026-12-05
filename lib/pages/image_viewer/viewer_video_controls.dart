// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:fluffychat/config/themes.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/widgets/menu_row.dart';
import 'package:material_ui/material_ui.dart';
import 'package:video_player/video_player.dart';

/// The video's controls in one 64 dp pill (md.comp.toolbar.floating), at
/// most [maxWidth] wide: play, the time, the scrubber, the length, volume,
/// speed and, given [onFullScreen], full screen. The viewer centres it.
class ViewerVideoControls extends StatefulWidget {
  final VideoPlayerController video;
  final bool fullScreen;

  /// Turns full screen on or off; without it the button is left out.
  final VoidCallback? onFullScreen;

  const ViewerVideoControls(
    this.video, {
    required this.fullScreen,
    this.onFullScreen,
    super.key,
  });

  static const height = 64.0;
  static const maxWidth = 760.0;
  static const speeds = [0.5, 0.75, 1.0, 1.25, 1.5, 2.0];

  @override
  State<ViewerVideoControls> createState() => _ViewerVideoControlsState();
}

class _ViewerVideoControlsState extends State<ViewerVideoControls> {
  bool _volumeHovered = false;
  double _volumeBeforeMute = 1;

  static String _time(Duration d) {
    final s = d.inSeconds;
    final minutes = (s ~/ 60).toString();
    final seconds = (s % 60).toString().padLeft(2, '0');
    if (s >= 3600) {
      return '${s ~/ 3600}:${(s ~/ 60 % 60).toString().padLeft(2, '0')}:'
          '$seconds';
    }
    return '$minutes:$seconds';
  }

  void _toggleMute() {
    final video = widget.video;
    if (video.value.volume > 0) {
      _volumeBeforeMute = video.value.volume;
      video.setVolume(0);
    } else {
      video.setVolume(_volumeBeforeMute);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final l10n = L10n.of(context);
    final tabular = theme.textTheme.labelMedium?.copyWith(
      fontFeatures: const [FontFeature.tabularFigures()],
      color: theme.colorScheme.onSurfaceVariant,
    );
    final sliderTheme = SliderTheme.of(
      context,
    ).copyWith(overlayShape: SliderComponentShape.noOverlay);
    return ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: ViewerVideoControls.maxWidth),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16),
        child: Material(
          key: const ValueKey('viewer-video-controls'),
          color: theme.colorScheme.surfaceContainer.withValues(alpha: 0.92),
          shape: const StadiumBorder(),
          elevation: 3,
          child: SizedBox(
            height: ViewerVideoControls.height,
            child: ValueListenableBuilder(
              valueListenable: widget.video,
              builder: (context, value, _) {
                final duration = value.duration;
                final total = duration.inMilliseconds;
                final position = total == 0
                    ? 0.0
                    : (value.position.inMilliseconds / total).clamp(0.0, 1.0);
                final buffered = total == 0 || value.buffered.isEmpty
                    ? null
                    : (value.buffered.last.end.inMilliseconds / total).clamp(
                        position,
                        1.0,
                      );
                final speed = value.playbackSpeed;
                return Row(
                  children: [
                    const SizedBox(width: 8),
                    IconButton.filled(
                      tooltip: value.isPlaying
                          ? l10n.pauseVideo
                          : l10n.playVideo,
                      onPressed: value.isPlaying
                          ? widget.video.pause
                          : widget.video.play,
                      icon: Icon(
                        value.isPlaying ? Icons.pause : Icons.play_arrow,
                      ),
                    ),
                    const SizedBox(width: 12),
                    Text(_time(value.position), style: tabular),
                    Expanded(
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 12),
                        child: SliderTheme(
                          data: sliderTheme,
                          child: Slider(
                            key: const ValueKey('viewer-scrubber'),
                            // Flutter's opt-in to the 2024 slider (md.comp.slider).
                            // ignore: deprecated_member_use
                            year2023: false,
                            value: position,
                            secondaryTrackValue: buffered,
                            onChanged: total == 0
                                ? null
                                : (v) => widget.video.seekTo(
                                    Duration(milliseconds: (v * total).round()),
                                  ),
                          ),
                        ),
                      ),
                    ),
                    Text(_time(duration), style: tabular),
                    const SizedBox(width: 8),
                    MouseRegion(
                      onEnter: (_) => setState(() => _volumeHovered = true),
                      onExit: (_) => setState(() => _volumeHovered = false),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          IconButton(
                            tooltip: value.volume > 0 ? l10n.mute : l10n.unmute,
                            onPressed: _toggleMute,
                            icon: Icon(
                              value.volume > 0
                                  ? Icons.volume_up_outlined
                                  : Icons.volume_off_outlined,
                            ),
                          ),
                          AnimatedContainer(
                            duration: FluffyThemes.animationDuration,
                            curve: FluffyThemes.animationCurve,
                            width: _volumeHovered ? 96 : 0,
                            child: ClipRect(
                              child: OverflowBox(
                                minWidth: 96,
                                maxWidth: 96,
                                alignment: Alignment.centerLeft,
                                child: SliderTheme(
                                  data: sliderTheme,
                                  child: Slider(
                                    // Flutter's opt-in to the 2024 slider (md.comp.slider).
                                    // ignore: deprecated_member_use
                                    year2023: false,
                                    value: value.volume.clamp(0.0, 1.0),
                                    onChanged: widget.video.setVolume,
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                    PopupMenuButton<double>(
                      tooltip: l10n.playbackSpeed,
                      initialValue: speed,
                      onSelected: widget.video.setPlaybackSpeed,
                      itemBuilder: (context) => [
                        for (final s in ViewerVideoControls.speeds)
                          PopupMenuItem(
                            value: s,
                            height: MenuRows.height,
                            child: Text(_speed(s)),
                          ),
                      ],
                      child: SizedBox(
                        width: 48,
                        height: 40,
                        child: Center(
                          child: Text(
                            _speed(speed),
                            style: theme.textTheme.labelLarge,
                          ),
                        ),
                      ),
                    ),
                    if (widget.onFullScreen != null)
                      IconButton(
                        tooltip: widget.fullScreen
                            ? l10n.exitFullScreen
                            : l10n.fullScreen,
                        onPressed: widget.onFullScreen,
                        icon: Icon(
                          widget.fullScreen
                              ? Icons.fullscreen_exit
                              : Icons.fullscreen,
                        ),
                      ),
                    const SizedBox(width: 8),
                  ],
                );
              },
            ),
          ),
        ),
      ),
    );
  }

  static String _speed(double speed) =>
      '${speed == speed.roundToDouble() ? speed.toInt() : speed}×';
}
