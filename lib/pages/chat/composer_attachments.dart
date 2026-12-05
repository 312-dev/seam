// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:io';

import 'package:chewie/chewie.dart';
import 'package:cross_file/cross_file.dart';
import 'package:fluffychat/config/themes.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pages/image_viewer/video_player.dart';
import 'package:fluffychat/utils/pending_pick.dart';
import 'package:fluffychat/utils/platform_infos.dart';
import 'package:fluffychat/utils/size_string.dart';
import 'package:fluffychat/utils/video_poster.dart';
import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:matrix/matrix.dart';
import 'package:mime/mime.dart';
import 'package:video_player/video_player.dart';

/// Side of the square thumbnail tile for one staged attachment.
const double _tileSize = 72;

/// Space between neighbouring tiles.
const double _gap = 8;

/// Room left above each tile so the remove badge can stick out past the
/// tile's top edge without being clipped by the list.
const double _topInset = 8;

/// How far the remove badge reaches past the tile's top and right edges.
const double _badgeOverhang = 6;

const double _badgeSize = 24;

/// Width of the ring in the composer's own colour that separates the badge
/// from the thumbnail underneath it.
const double _badgeRing = 2;

/// Minimum touch target for the remove badge.
const double _hitTarget = 48;

/// Attachments the user has picked but not sent yet, shown as a row of
/// removable thumbnails inside the message composer, above the text field.
///
/// Each file becomes a rounded square tile: a picture for images, the first
/// frame for videos (a placeholder until it is read), and an icon with the
/// file name for anything else. Tapping a picture opens it full screen, and
/// tapping a video plays it full screen. A file picked in the gallery that
/// is still being copied ([PendingPickFile]) shows the platform's thumbnail
/// with a progress ring over it until the copy is done.
/// A small round badge on the tile's top-right corner removes it through
/// [onRemove]. The strip collapses to nothing when [files] is empty and
/// animates its height as the first file arrives or the last one leaves.
class ComposerAttachmentStrip extends StatelessWidget {
  final List<XFile> files;
  final void Function(XFile file) onRemove;

  /// Reads a video's first frame for its tile; [VideoPoster.forFile] by
  /// default, for a file on disk.
  final Future<Uint8List?> Function(XFile file)? videoPoster;

  const ComposerAttachmentStrip({
    required this.files,
    required this.onRemove,
    this.videoPoster,
    super.key,
  });

  static Future<Uint8List?> _posterOnDisk(XFile file) =>
      _isOnDisk(file) ? VideoPoster.forFile(file.path) : Future.value(null);

  @override
  Widget build(BuildContext context) {
    return AnimatedSize(
      duration: FluffyThemes.animationDuration,
      curve: FluffyThemes.animationCurve,
      alignment: Alignment.bottomCenter,
      child: files.isEmpty
          ? const SizedBox.shrink()
          : SizedBox(
              height: _topInset + _tileSize,
              child: ListView.builder(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.only(left: 12, right: 4),
                itemCount: files.length,
                itemBuilder: (context, i) {
                  final file = files[i];
                  return _AttachmentChip(
                    key: ObjectKey(file),
                    file: file,
                    onRemove: () => onRemove(file),
                    poster: videoPoster ?? _posterOnDisk,
                  );
                },
              ),
            ),
    );
  }
}

/// One tile plus its remove badge.
///
/// The item is wider and taller than the tile so that the whole 48dp badge
/// target sits inside the item's bounds: a [Stack] only receives taps within
/// its own size, so a target hanging outside it would lose part of its area.
class _AttachmentChip extends StatelessWidget {
  final XFile file;
  final VoidCallback onRemove;
  final Future<Uint8List?> Function(XFile file) poster;

  const _AttachmentChip({
    required this.file,
    required this.onRemove,
    required this.poster,
    super.key,
  });

  @override
  Widget build(BuildContext context) {
    final mimeType = file.mimeType ?? lookupMimeType(file.name) ?? '';
    final Widget preview;
    if (file case final PendingPickFile pending) {
      // The tile of a file still being copied: its thumbnail now, a ring
      // over it until the copy is done, then it opens like any other.
      final isVideo = mimeType.startsWith('video/');
      final tile = _PendingPreview(file: pending, isVideo: isVideo);
      preview = ListenableBuilder(
        listenable: pending.progress,
        builder: (context, _) => !pending.isReady || !_isOnDisk(pending)
            ? tile
            : GestureDetector(
                onTap: () => Navigator.of(context, rootNavigator: true).push(
                  MaterialPageRoute<void>(
                    fullscreenDialog: true,
                    builder: (_) => isVideo
                        ? _FullScreenVideo(file: pending)
                        : _FullScreenImage(file: pending),
                  ),
                ),
                child: tile,
              ),
      );
    } else if (mimeType.startsWith('image/')) {
      // Tapping a picture opens it full screen, as a sent one would.
      preview = GestureDetector(
        onTap: () => Navigator.of(context, rootNavigator: true).push(
          MaterialPageRoute<void>(
            fullscreenDialog: true,
            builder: (_) => _FullScreenImage(file: file),
          ),
        ),
        child: _ImagePreview(file: file),
      );
    } else if (mimeType.startsWith('video/')) {
      final video = _VideoPreview(file: file, poster: poster);
      // Tapping a video plays it full screen, where videos can be played
      // and the file is on disk for the player to read.
      preview = PlatformInfos.supportsVideoPlayer && _isOnDisk(file)
          ? GestureDetector(
              onTap: () => Navigator.of(context, rootNavigator: true).push(
                MaterialPageRoute<void>(
                  fullscreenDialog: true,
                  builder: (_) => _FullScreenVideo(file: file),
                ),
              ),
              child: video,
            )
          : video;
    } else {
      preview = _FilePreview(file: file, mimeType: mimeType);
    }

    return SizedBox(
      width: _tileSize + _gap,
      height: _topInset + _tileSize,
      child: Stack(
        children: [
          Positioned(
            left: 0,
            top: _topInset,
            width: _tileSize,
            height: _tileSize,
            child: ClipRRect(
              borderRadius: BorderRadius.circular(16),
              child: preview,
            ),
          ),
          Positioned(
            // Puts the badge's outer edge _badgeOverhang past the tile's
            // top-right corner, with the target filling the space around it.
            right: _gap - _badgeOverhang - _badgeRing,
            top: _topInset - _badgeOverhang - _badgeRing,
            child: _RemoveBadge(onRemove: onRemove),
          ),
        ],
      ),
    );
  }
}

class _RemoveBadge extends StatelessWidget {
  final VoidCallback onRemove;

  const _RemoveBadge({required this.onRemove});

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    // The ring takes the colour of the surface the strip sits on, so the
    // badge reads as cut out of the thumbnail in either theme.
    final ringColor =
        Material.maybeOf(context)?.color ?? colorScheme.surfaceContainer;
    const ringSize = _badgeSize + 2 * _badgeRing;

    return Semantics(
      button: true,
      label: L10n.of(context).removeAttachment,
      excludeSemantics: true,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onRemove,
        child: Padding(
          // The target extends left and down from the badge; the item's
          // top and right edges bound it on the other two sides.
          padding: const EdgeInsets.only(
            left: _hitTarget - ringSize,
            bottom: _hitTarget - ringSize,
          ),
          child: Container(
            width: ringSize,
            height: ringSize,
            alignment: Alignment.center,
            decoration: BoxDecoration(color: ringColor, shape: BoxShape.circle),
            child: Container(
              width: _badgeSize,
              height: _badgeSize,
              decoration: BoxDecoration(
                color: colorScheme.inverseSurface,
                shape: BoxShape.circle,
              ),
              child: Icon(
                Icons.close,
                size: 16,
                color: colorScheme.onInverseSurface,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Whether [file] can be read from its path. A file held only in memory can
/// still carry a path: a keyboard-inserted GIF sets its file name there so
/// the name survives, and nothing exists on disk at that path.
bool _isOnDisk(XFile file) =>
    !kIsWeb && file.path.isNotEmpty && File(file.path).existsSync();

/// The tile of a [PendingPickFile]: the platform's thumbnail of the picked
/// photo or video (a plain tile until it has made one), a play badge on a
/// video, and while the file copies a small ring over a scrim, filling with
/// the copy's progress.
class _PendingPreview extends StatelessWidget {
  final PendingPickFile file;
  final bool isVideo;

  const _PendingPreview({required this.file, required this.isVideo});

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final cacheWidth = (_tileSize * MediaQuery.devicePixelRatioOf(context))
        .round();
    return Stack(
      fit: StackFit.expand,
      children: [
        ValueListenableBuilder<Uint8List?>(
          valueListenable: file.frameNotifier,
          builder: (context, frame, _) => frame == null
              ? _IconTile(
                  icon: isVideo ? Icons.videocam : Icons.image_outlined,
                  colorScheme: colorScheme,
                )
              : Image.memory(
                  frame,
                  fit: BoxFit.cover,
                  cacheWidth: cacheWidth,
                  gaplessPlayback: true,
                  errorBuilder: (context, _, _) => _IconTile(
                    icon: isVideo ? Icons.videocam : Icons.image_outlined,
                    colorScheme: colorScheme,
                  ),
                ),
        ),
        if (isVideo)
          Positioned(
            left: 6,
            bottom: 6,
            child: Container(
              width: 20,
              height: 20,
              decoration: BoxDecoration(
                color: colorScheme.inverseSurface,
                shape: BoxShape.circle,
              ),
              child: Icon(
                Icons.play_arrow,
                size: 14,
                color: colorScheme.onInverseSurface,
              ),
            ),
          ),
        ListenableBuilder(
          listenable: file.progress,
          builder: (context, _) => file.isReady
              ? const SizedBox.shrink()
              : ColoredBox(
                  key: const ValueKey('copy-ring'),
                  color: Colors.black38,
                  child: Center(
                    child: SizedBox.square(
                      dimension: 28,
                      child: CircularProgressIndicator(
                        value: file.progress.value,
                        strokeWidth: 3,
                        color: Colors.white,
                        backgroundColor: Colors.white24,
                      ),
                    ),
                  ),
                ),
        ),
      ],
    );
  }
}

/// Image thumbnail, decoded at tile size to keep memory low.
///
/// Native platforms read straight from the picked file's path. On the web,
/// and for files that only exist in memory (an edited image, or a GIF from
/// the keyboard, for example), the bytes are read once and kept for the life
/// of the tile.
class _ImagePreview extends StatefulWidget {
  final XFile file;

  const _ImagePreview({required this.file});

  @override
  State<_ImagePreview> createState() => _ImagePreviewState();
}

class _ImagePreviewState extends State<_ImagePreview> {
  Future<Uint8List>? _bytes;

  late final bool _hasNativePath = _isOnDisk(widget.file);

  @override
  void initState() {
    super.initState();
    if (!_hasNativePath) _bytes = widget.file.readAsBytes();
  }

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final cacheWidth = (_tileSize * MediaQuery.devicePixelRatioOf(context))
        .round();
    Widget errorBuilder(BuildContext context, Object error, StackTrace? _) =>
        _IconTile(icon: Icons.broken_image_outlined, colorScheme: colorScheme);

    if (_hasNativePath) {
      return Image.file(
        File(widget.file.path),
        fit: BoxFit.cover,
        cacheWidth: cacheWidth,
        errorBuilder: errorBuilder,
      );
    }
    return FutureBuilder<Uint8List>(
      future: _bytes,
      builder: (context, snapshot) {
        final data = snapshot.data;
        if (data == null) {
          return snapshot.hasError
              ? _IconTile(
                  icon: Icons.broken_image_outlined,
                  colorScheme: colorScheme,
                )
              : ColoredBox(color: colorScheme.surfaceContainerHighest);
        }
        return Image.memory(
          data,
          fit: BoxFit.cover,
          cacheWidth: cacheWidth,
          gaplessPlayback: true,
          errorBuilder: errorBuilder,
        );
      },
    );
  }
}

/// A staged picture on its own page, at full size with pinch to zoom.
class _FullScreenImage extends StatelessWidget {
  final XFile file;

  const _FullScreenImage({required this.file});

  @override
  Widget build(BuildContext context) {
    Widget errorBuilder(BuildContext context, Object error, StackTrace? _) =>
        const Icon(Icons.broken_image_outlined, color: Colors.white, size: 48);
    final hasNativePath = _isOnDisk(file);
    return Scaffold(
      backgroundColor: Colors.black,
      extendBodyBehindAppBar: true,
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        foregroundColor: Colors.white,
        elevation: 0,
        leading: const CloseButton(),
      ),
      body: InteractiveViewer(
        minScale: 1,
        maxScale: 10,
        child: Center(
          child: hasNativePath
              ? Image.file(
                  File(file.path),
                  fit: BoxFit.contain,
                  errorBuilder: errorBuilder,
                )
              : FutureBuilder<Uint8List>(
                  future: file.readAsBytes(),
                  builder: (context, snapshot) {
                    final data = snapshot.data;
                    if (data == null) return const SizedBox.shrink();
                    return Image.memory(
                      data,
                      fit: BoxFit.contain,
                      errorBuilder: errorBuilder,
                    );
                  },
                ),
        ),
      ),
    );
  }
}

/// A video's tile: its first frame once [poster] has read it, faded in
/// over a placeholder shown until then (or for good, when no frame can be
/// read), with a play badge on top.
class _VideoPreview extends StatefulWidget {
  final XFile file;
  final Future<Uint8List?> Function(XFile file) poster;

  const _VideoPreview({required this.file, required this.poster});

  @override
  State<_VideoPreview> createState() => _VideoPreviewState();
}

class _VideoPreviewState extends State<_VideoPreview> {
  late final Future<Uint8List?> _poster = widget.poster(widget.file);

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final cacheWidth = (_tileSize * MediaQuery.devicePixelRatioOf(context))
        .round();
    return Stack(
      fit: StackFit.expand,
      children: [
        FutureBuilder<Uint8List?>(
          future: _poster,
          builder: (context, snapshot) {
            final poster = snapshot.data;
            return AnimatedSwitcher(
              duration: FluffyThemes.animationDuration,
              child: poster == null
                  ? _IconTile(
                      key: const ValueKey('video-placeholder'),
                      icon: Icons.videocam,
                      colorScheme: colorScheme,
                    )
                  : Image.memory(
                      poster,
                      key: const ValueKey('video-poster'),
                      fit: BoxFit.cover,
                      width: _tileSize,
                      height: _tileSize,
                      // Posters are full-size frames; decode them at the
                      // size of the tile.
                      cacheWidth: cacheWidth,
                      errorBuilder: (context, _, _) => _IconTile(
                        icon: Icons.videocam,
                        colorScheme: colorScheme,
                      ),
                    ),
            );
          },
        ),
        Positioned(
          left: 6,
          bottom: 6,
          child: Container(
            width: 20,
            height: 20,
            decoration: BoxDecoration(
              color: colorScheme.inverseSurface,
              shape: BoxShape.circle,
            ),
            child: Icon(
              Icons.play_arrow,
              size: 14,
              color: colorScheme.onInverseSurface,
            ),
          ),
        ),
      ],
    );
  }
}

/// A staged video on its own page, playing with the controls of a received
/// one, and a close button.
class _FullScreenVideo extends StatefulWidget {
  final XFile file;

  const _FullScreenVideo({required this.file});

  @override
  State<_FullScreenVideo> createState() => _FullScreenVideoState();
}

class _FullScreenVideoState extends State<_FullScreenVideo> {
  late final VideoPlayerController _video = VideoPlayerController.file(
    File(widget.file.path),
  );
  ChewieController? _chewie;
  bool _failed = false;

  @override
  void initState() {
    super.initState();
    _open();
  }

  Future<void> _open() async {
    try {
      await _video.initialize();
      if (!mounted) return;
      setState(() => _chewie = videoChewieController(_video, looping: true));
    } catch (e, s) {
      Logs().w('Unable to play a staged video', e, s);
      if (mounted) setState(() => _failed = true);
    }
  }

  @override
  void dispose() {
    _chewie?.dispose();
    _video.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final chewie = _chewie;
    return Scaffold(
      key: const ValueKey('staged-video'),
      backgroundColor: Colors.black,
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        foregroundColor: Colors.white,
        elevation: 0,
        leading: const CloseButton(),
      ),
      body: SafeArea(
        child: Center(
          child: chewie != null
              ? Chewie(controller: chewie)
              : _failed
              ? const Icon(Icons.error_outline, color: Colors.white, size: 48)
              : const CircularProgressIndicator.adaptive(),
        ),
      ),
    );
  }
}

/// Tile for files that have no visual preview: a type icon, the file name
/// and, once known, its size.
class _FilePreview extends StatefulWidget {
  final XFile file;
  final String mimeType;

  const _FilePreview({required this.file, required this.mimeType});

  @override
  State<_FilePreview> createState() => _FilePreviewState();
}

class _FilePreviewState extends State<_FilePreview> {
  late final Future<int> _length = widget.file.length();

  IconData get _icon {
    final mimeType = widget.mimeType;
    if (mimeType.startsWith('audio/')) return Icons.audio_file_outlined;
    if (mimeType == 'application/pdf') return Icons.picture_as_pdf_outlined;
    if (mimeType.startsWith('text/')) return Icons.description_outlined;
    if (mimeType.contains('zip') ||
        mimeType.contains('compressed') ||
        mimeType.contains('tar')) {
      return Icons.folder_zip_outlined;
    }
    return Icons.insert_drive_file_outlined;
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final textStyle = theme.textTheme.labelSmall?.copyWith(
      color: colorScheme.onSurfaceVariant,
    );
    return ColoredBox(
      color: colorScheme.surfaceContainerHighest,
      child: Padding(
        padding: const EdgeInsets.all(6),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(_icon, size: 20, color: colorScheme.onSurfaceVariant),
            const Spacer(),
            Text(
              widget.file.name,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: textStyle,
            ),
            FutureBuilder<int>(
              future: _length,
              builder: (context, snapshot) {
                final length = snapshot.data;
                if (length == null) return const SizedBox.shrink();
                return Text(
                  length.sizeString,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: textStyle,
                );
              },
            ),
          ],
        ),
      ),
    );
  }
}

/// Tonal tile with a centred icon, used for videos and unreadable images.
class _IconTile extends StatelessWidget {
  final IconData icon;
  final ColorScheme colorScheme;

  const _IconTile({required this.icon, required this.colorScheme, super.key});

  @override
  Widget build(BuildContext context) {
    return ColoredBox(
      color: colorScheme.surfaceContainerHighest,
      child: Center(
        child: Icon(icon, size: 28, color: colorScheme.onSurfaceVariant),
      ),
    );
  }
}
