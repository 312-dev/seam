// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pages/chat/events/media_sending_indicator.dart';
import 'package:fluffychat/utils/download_progress.dart';
import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

/// Builds with the progress of the download under [downloadKey] (see
/// [DownloadProgressHub]), null while none runs. It listens for the whole
/// time it is mounted, so a download that starts or that was already running
/// when the widget appeared both show, and only the subtree [builder]
/// returns is rebuilt when the progress moves.
class DownloadProgressBuilder extends StatefulWidget {
  final String downloadKey;
  final Widget Function(BuildContext context, DownloadProgress? progress)
  builder;
  final DownloadProgressHub? hub;

  const DownloadProgressBuilder({
    required this.downloadKey,
    required this.builder,
    this.hub,
    super.key,
  });

  @override
  State<DownloadProgressBuilder> createState() =>
      _DownloadProgressBuilderState();
}

class _DownloadProgressBuilderState extends State<DownloadProgressBuilder> {
  DownloadProgress? _progress;
  VoidCallback? _stopListening;

  DownloadProgressHub get _hub => widget.hub ?? DownloadProgressHub.shared;

  @override
  void initState() {
    super.initState();
    _listen();
  }

  @override
  void didUpdateWidget(DownloadProgressBuilder oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.downloadKey != widget.downloadKey ||
        oldWidget.hub != widget.hub) {
      _stopListening?.call();
      _listen();
    }
  }

  void _listen() {
    _progress = _hub.progressOf(widget.downloadKey);
    _stopListening = _hub.listen(widget.downloadKey, (progress) {
      if (!mounted || progress == _progress) return;
      setState(() => _progress = progress);
    });
  }

  @override
  void dispose() {
    _stopListening?.call();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.builder(context, _progress);
}

/// The ring a download control shows while it downloads, in the footprint of
/// the icon it replaces: [size] square. From 36 up it is the dark disc with
/// the percentage inside that [MediaSendingIndicator] uses; smaller, a bare
/// ring in the icon color, since a percentage would not fit. Indeterminate
/// while [progress] is null. The percentage is announced to screen readers
/// as the value of [label].
class DownloadProgressRing extends StatelessWidget {
  final double? progress;
  final double size;
  final String? label;

  const DownloadProgressRing({
    required this.progress,
    required this.size,
    this.label,
    super.key,
  });

  @override
  Widget build(BuildContext context) {
    final progress = this.progress;
    final ring = size >= 36
        ? MediaProgressDisc(progress: progress, size: size)
        : SizedBox.square(
            dimension: size,
            child: Padding(
              padding: const EdgeInsets.all(2),
              child: CircularProgressIndicator(
                value: progress,
                strokeWidth: 2.5,
                color: IconTheme.of(context).color,
                backgroundColor: IconTheme.of(context).color?.withAlpha(60),
              ),
            ),
          );
    return Semantics(
      container: true,
      excludeSemantics: true,
      label: label ?? L10n.of(context).downloadFile,
      value: progress == null ? null : '${(progress * 100).round()}%',
      child: ring,
    );
  }
}
