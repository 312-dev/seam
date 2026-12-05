// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:fluffychat/config/themes.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pages/image_viewer/video_player.dart';
import 'package:fluffychat/utils/date_time_extension.dart';
import 'package:fluffychat/utils/download_progress.dart';
import 'package:fluffychat/utils/mac_window_chrome.dart';
import 'package:fluffychat/utils/platform_infos.dart';
import 'package:fluffychat/utils/windows_shell.dart';
import 'package:fluffychat/widgets/avatar.dart';
import 'package:fluffychat/widgets/download_progress_builder.dart';
import 'package:fluffychat/widgets/menu_row.dart';
import 'package:fluffychat/widgets/mxc_image.dart';
import 'package:material_ui/material_ui.dart';
import 'package:matrix/matrix.dart';

import 'image_viewer.dart';
import 'image_viewer_view.dart';
import 'viewer_video_controls.dart';

/// The media viewer's layout on the desktop, after Google Photos on the web:
/// the picture fitted to the whole window with letterboxing, and over it, on
/// scrims, a top bar (close, sender and time, zoom, the actions and the
/// window buttons), arrows either side, and at the bottom the video controls
/// above the strip of the chat's media, both centred. The bars fade while the
/// mouse rests.
class DesktopImageViewerView extends StatelessWidget {
  final ImageViewerController controller;

  const DesktopImageViewerView(this.controller, {super.key});

  /// The top bar's height, the app's own title bar's.
  static const barHeight = 48.0;

  @override
  Widget build(BuildContext context) {
    final theme = FluffyThemes.buildTheme(context, Brightness.dark);
    final chrome = controller.chromeVisible;
    final event = controller.currentEvent;
    final video = event.messageType == MessageTypes.Video
        ? controller.currentVideo
        : null;
    final filmstrip =
        controller.filmstripVisible && controller.allEvents.length > 1;
    // On macOS the window buttons float over the viewer's top left corner, so
    // its bar starts below the band they take (none in full screen).
    final windowButtons = MacWindowChrome.titleBarHeight.value > 0
        ? MediaQuery.paddingOf(context).top
        : 0.0;
    return Theme(
      data: theme,
      child: KeyboardListener(
        focusNode: controller.focusNode,
        autofocus: true,
        onKeyEvent: controller.onKeyEvent,
        // The viewer covers the whole window, a title bar the app draws
        // included, so the padding kept for that bar is dropped.
        child: MediaQuery.removePadding(
          context: context,
          removeTop: true,
          child: MouseRegion(
            onHover: (_) => controller.onPointerActivity(),
            cursor: chrome ? MouseCursor.defer : SystemMouseCursors.none,
            child: Scaffold(
              backgroundColor: Colors.black,
              body: Stack(
                children: [
                  Positioned.fill(child: _pages(context)),
                  Positioned(
                    top: 0,
                    left: 0,
                    right: 0,
                    height: 128 + windowButtons,
                    child: const _Scrim(top: true),
                  ).fadeWith(chrome),
                  if (video != null || filmstrip)
                    const Positioned(
                      bottom: 0,
                      left: 0,
                      right: 0,
                      height: 192,
                      child: _Scrim(top: false),
                    ).fadeWith(chrome),
                  Positioned(
                    top: windowButtons,
                    left: 0,
                    right: 0,
                    child: _onChrome(_TopBar(controller)).fadeWith(chrome),
                  ),
                  for (final next in [false, true])
                    if (next ? controller.canGoNext : controller.canGoBack)
                      Align(
                        alignment: next
                            ? Alignment.centerRight
                            : Alignment.centerLeft,
                        child: Padding(
                          padding: const EdgeInsets.all(16),
                          child: _onChrome(
                            _Arrow(next: next, controller: controller),
                          ),
                        ),
                      ).fadeWith(chrome),
                  // The controls and the strip share one column, so they
                  // stack and never meet.
                  Positioned(
                    left: 0,
                    right: 0,
                    bottom: 0,
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        if (video != null)
                          Padding(
                            padding: const EdgeInsets.only(bottom: 16),
                            child: _onChrome(
                              ViewerVideoControls(
                                video,
                                fullScreen: controller.fullScreen,
                                onFullScreen: controller.canFullScreen
                                    ? controller.toggleFullScreen
                                    : null,
                              ),
                            ),
                          ),
                        if (filmstrip)
                          Padding(
                            padding: const EdgeInsets.only(bottom: 8),
                            child: ViewerFilmstrip(
                              controller,
                              hover: _onChrome,
                            ),
                          ),
                      ],
                    ).fadeWith(chrome),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  /// Keeps the bars up while the mouse is on [child].
  Widget _onChrome(Widget child) =>
      ChromeHover(controller: controller, child: child);

  Widget _pages(BuildContext context) => PageView.builder(
    physics: controller.zoomed
        ? const NeverScrollableScrollPhysics()
        : const PageScrollPhysics(),
    controller: controller.pageController,
    onPageChanged: controller.onPageChanged,
    itemCount: controller.allEvents.length,
    itemBuilder: (context, i) {
      final event = controller.allEvents[i];
      if (event.messageType == MessageTypes.Video) {
        // A click plays or pauses, as in a browser's video.
        return GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: controller.togglePlay,
          child: EventVideoPlayer(
            event,
            startAt: event.eventId == controller.widget.event.eventId
                ? controller.widget.videoStartPosition
                : null,
            onController: (video) => controller.onVideoController(event, video),
          ),
        );
      }
      return ZoomableMedia(
        key: controller.zoomKey(event),
        onTap: controller.onPointerActivity,
        onZoomChanged: controller.onZoomChanged,
        onScaleChanged: (scale) => controller.onScaleChanged(event, scale),
        child: Hero(
          tag: event.eventId,
          flightShuttleBuilder: _flight,
          child: MxcImage(
            key: controller.pictureKey(event),
            event: event,
            fit: BoxFit.contain,
            isThumbnail: false,
            animated: true,
            // Keeps a 12 MP photo from becoming a 48 MB texture; 4096 px
            // still leaves headroom for zoom.
            maxDecodeDimension: 4096,
            centered: true,
          ),
        ),
      );
    },
  );

  /// What flies between a bubble and the viewer: the viewer's own picture on
  /// the way in, and on the way back the bubble's, scaled as a whole. The
  /// bubble's picture has a size of its own, which it would otherwise keep in
  /// the corner of the larger box it flies in.
  static Widget _flight(
    BuildContext context,
    Animation<double> animation,
    HeroFlightDirection direction,
    BuildContext from,
    BuildContext to,
  ) {
    final child = (to.widget as Hero).child;
    if (direction == HeroFlightDirection.push) return child;
    final bubble = to.findRenderObject()! as RenderBox;
    return FittedBox(
      child: SizedBox.fromSize(size: bubble.size, child: child),
    );
  }
}

/// Tells [controller] while the mouse is on [child], one of the bars'
/// controls, so the bars stay up. A control that goes away under the mouse
/// (an arrow on the last picture) gets no exit from its [MouseRegion], so
/// it says so as it goes.
class ChromeHover extends StatefulWidget {
  final ImageViewerController controller;
  final Widget child;

  const ChromeHover({required this.controller, required this.child, super.key});

  @override
  State<ChromeHover> createState() => _ChromeHoverState();
}

class _ChromeHoverState extends State<ChromeHover> {
  bool _inside = false;

  @override
  void dispose() {
    if (_inside) widget.controller.onChromeHoverGone();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => MouseRegion(
    onEnter: (_) {
      _inside = true;
      widget.controller.onPointerOnChrome(true);
    },
    onExit: (_) {
      _inside = false;
      widget.controller.onPointerOnChrome(false);
    },
    child: widget.child,
  );
}

extension on Widget {
  /// Fades this in and out with the bars, taking no pointer while hidden.
  Widget fadeWith(bool visible) => _Fade(visible: visible, child: this);
}

class _Fade extends StatelessWidget {
  final bool visible;
  final Widget child;

  const _Fade({required this.visible, required this.child});

  @override
  Widget build(BuildContext context) {
    final child = this.child;
    final faded = IgnorePointer(
      ignoring: !visible,
      child: AnimatedOpacity(
        opacity: visible ? 1 : 0,
        duration: FluffyThemes.animationDuration,
        curve: FluffyThemes.animationCurve,
        child: child is Positioned ? child.child : child,
      ),
    );
    // A Positioned has to stay the Stack's direct child.
    if (child is Positioned) {
      return Positioned(
        left: child.left,
        top: child.top,
        right: child.right,
        bottom: child.bottom,
        width: child.width,
        height: child.height,
        child: faded,
      );
    }
    return faded;
  }
}

/// Black shading behind the bars that keeps them readable on a bright
/// picture (md.sys.color.scrim is black).
class _Scrim extends StatelessWidget {
  final bool top;

  const _Scrim({required this.top});

  @override
  Widget build(BuildContext context) => DecoratedBox(
    decoration: BoxDecoration(
      gradient: LinearGradient(
        begin: top ? Alignment.topCenter : Alignment.bottomCenter,
        end: top ? Alignment.bottomCenter : Alignment.topCenter,
        colors: const [
          Color(0xCC000000),
          Color(0x80000000),
          Colors.transparent,
        ],
        stops: const [0, 0.45, 1],
      ),
    ),
  );
}

/// The top bar, as high as the app's title bar: close, the sender and time,
/// which of the chat's media this is, then the zoom, the actions and the
/// window buttons. Its empty middle moves the window.
///
/// A window too narrow for all of that, a chat window above all, moves the
/// actions into the More menu ([actionsWidth]), and a narrower one still
/// keeps only close, the sender's name and that menu ([zoomWidth]).
class _TopBar extends StatelessWidget {
  final ImageViewerController controller;

  const _TopBar(this.controller);

  /// The narrowest bar that holds every action, and the narrowest that
  /// holds the zoom and the count beside the More menu, both without the
  /// window buttons the app draws ([windowButtonsWidth]).
  static const double actionsWidth = 700;
  static const double zoomWidth = 450;

  /// The room the window buttons take in the bar: Windows' three, or on
  /// Linux the GNOME buttons the desktop's layout puts at either end; none
  /// on macOS, whose buttons sit above the bar.
  static double get windowButtonsWidth => PlatformInfos.isWindows
      ? 184
      : WindowsChrome.drawsTitleBar
      ? WindowsChrome.startButtonsWidth + WindowsChrome.endButtonsWidth
      : 0;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) => _build(context, constraints.maxWidth),
  );

  Widget _build(BuildContext context, double width) {
    final buttons = windowButtonsWidth;
    final actionsInBar = width >= actionsWidth + buttons;
    final roomForZoom = width >= zoomWidth + buttons;
    final theme = Theme.of(context);
    final l10n = L10n.of(context);
    final event = controller.currentEvent;
    final sender = event.senderFromMemoryOrFallback;
    final name = sender.calcDisplayname();
    final sent = event.originServerTs;
    final subtle = theme.textTheme.bodySmall?.copyWith(
      color: theme.colorScheme.onSurfaceVariant,
      fontFeatures: const [FontFeature.tabularFigures()],
    );
    final count = controller.allEvents.length;
    final sentBy = Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          name,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: theme.textTheme.titleSmall,
        ),
        Text(
          '${sent.localizedDate(context)} • '
          '${sent.localizedTimeOfDay(context)}',
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: subtle,
        ),
      ],
    );
    return SizedBox(
      height: DesktopImageViewerView.barHeight,
      child: Row(
        children: [
          // Linux: the window buttons the desktop puts at the left end.
          if (WindowsChrome.startButtonsWidth > 0)
            const WindowButtons(atStart: true),
          const SizedBox(width: 4),
          _BarButton(
            icon: Icons.close,
            tooltip: l10n.close,
            onPressed: controller.close,
          ),
          const SizedBox(width: 4),
          if (roomForZoom) ...[
            Avatar(mxContent: sender.avatarUrl, name: name, size: 28),
            const SizedBox(width: 10),
            // Capped, not flexible, so the move area alone takes the free
            // space and the actions sit at the right edge.
            ConstrainedBox(
              constraints: BoxConstraints(
                maxWidth: (width - 760).clamp(80, 320),
              ),
              child: sentBy,
            ),
          ] else
            // The narrowest bar: the name gives way before anything else.
            Flexible(child: sentBy),
          if (count > 1 && roomForZoom) ...[
            const SizedBox(width: 16),
            Text(
              l10n.mediaPosition(controller.currentIndex + 1, count),
              style: subtle,
            ),
          ],
          // Windows and Linux: the bar stands in for the covered title bar.
          // On macOS the band above the bar, where the window buttons are,
          // moves the window itself.
          Expanded(
            child: WindowsChrome.drawsTitleBar
                ? const WindowMoveArea(child: SizedBox.expand())
                : const SizedBox.expand(),
          ),
          if (event.messageType != MessageTypes.Video && roomForZoom) ...[
            _ZoomControl(controller),
            const SizedBox(width: 8),
          ],
          if (actionsInBar) ...[
            if (count > 1)
              _BarButton(
                icon: Icons.view_carousel_outlined,
                tooltip: controller.filmstripVisible
                    ? l10n.hideThumbnails
                    : l10n.showThumbnails,
                selected: controller.filmstripVisible,
                onPressed: controller.toggleFilmstrip,
              ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 6),
              child: SizedBox(
                height: 24,
                child: VerticalDivider(
                  width: 1,
                  color: theme.colorScheme.outlineVariant,
                ),
              ),
            ),
            DownloadProgressBuilder(
              downloadKey: DownloadProgressHub.saveKey(controller.currentEvent),
              builder: (context, progress) => _BarButton(
                icon: Icons.download_outlined,
                tooltip: l10n.downloadFile,
                downloading: progress != null,
                progress: progress?.fraction,
                onPressed: () => controller.saveFileAction(context),
              ),
            ),
            _BarButton(
              icon: Icons.shortcut_outlined,
              tooltip: l10n.forward,
              onPressed: controller.forwardAction,
            ),
            if (controller.canReply)
              _BarButton(
                icon: Icons.reply_outlined,
                tooltip: l10n.reply,
                onPressed: controller.replyAction,
              ),
            if (controller.widget.onShowInChat != null)
              _BarButton(
                icon: Icons.chat_outlined,
                tooltip: l10n.showInChat,
                onPressed: controller.showInChatAction,
              ),
          ],
          if (controller.canFullScreen || !actionsInBar)
            PopupMenuButton<void>(
              tooltip: l10n.more,
              icon: const Icon(Icons.more_vert, size: 22),
              itemBuilder: (_) => [
                if (!actionsInBar) ...[
                  if (count > 1)
                    menuRow(
                      onTap: controller.toggleFilmstrip,
                      icon: Icons.view_carousel_outlined,
                      label: controller.filmstripVisible
                          ? l10n.hideThumbnails
                          : l10n.showThumbnails,
                    ),
                  menuRow(
                    onTap: () => controller.saveFileAction(context),
                    icon: Icons.download_outlined,
                    label: l10n.downloadFile,
                  ),
                  menuRow(
                    onTap: controller.forwardAction,
                    icon: Icons.shortcut_outlined,
                    label: l10n.forward,
                  ),
                  if (controller.canReply)
                    menuRow(
                      onTap: controller.replyAction,
                      icon: Icons.reply_outlined,
                      label: l10n.reply,
                    ),
                  if (controller.widget.onShowInChat != null)
                    menuRow(
                      onTap: controller.showInChatAction,
                      icon: Icons.chat_outlined,
                      label: l10n.showInChat,
                    ),
                ],
                if (controller.canFullScreen)
                  menuRow(
                    onTap: controller.toggleFullScreen,
                    icon: controller.fullScreen
                        ? Icons.fullscreen_exit
                        : Icons.fullscreen,
                    label: controller.fullScreen
                        ? l10n.exitFullScreen
                        : l10n.fullScreen,
                  ),
              ],
            ),
          const SizedBox(width: 8),
          // Windows and Linux: the window's own buttons, which the viewer
          // covers. On macOS AppKit keeps the traffic lights, and
          // window_manager, which these buttons use, is never set up there.
          if (WindowsChrome.drawsTitleBar) const WindowButtons(),
        ],
      ),
    );
  }
}

/// A 40 dp icon button (md.comp.icon-button.small) in a 44 dp pointer
/// target.
class _BarButton extends StatelessWidget {
  final IconData icon;
  final String tooltip;
  final VoidCallback onPressed;
  final bool selected;

  /// Whether the button's action is under way: its icon is then a ring
  /// filling to [progress] (indeterminate when null).
  final bool downloading;
  final double? progress;

  const _BarButton({
    required this.icon,
    required this.tooltip,
    required this.onPressed,
    this.selected = false,
    this.downloading = false,
    this.progress,
  });

  @override
  Widget build(BuildContext context) => SizedBox.square(
    dimension: 44,
    child: Center(
      child: IconButton(
        tooltip: tooltip,
        isSelected: selected,
        style: IconButton.styleFrom(
          fixedSize: const Size.square(40),
          padding: EdgeInsets.zero,
          backgroundColor: selected
              ? Theme.of(context).colorScheme.secondaryContainer
              : null,
        ),
        onPressed: onPressed,
        icon: downloading
            ? DownloadProgressRing(progress: progress, size: 22)
            : Icon(icon, size: 22),
      ),
    ),
  );
}

/// Zoom out, the zoom as a percentage of the fitted picture (a click fits
/// it again), zoom in.
class _ZoomControl extends StatelessWidget {
  final ImageViewerController controller;

  const _ZoomControl(this.controller);

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final l10n = L10n.of(context);
    final scale = controller.zoomScale;
    return Container(
      height: 36,
      decoration: ShapeDecoration(
        shape: const StadiumBorder(),
        color: theme.colorScheme.surfaceContainerHigh.withValues(alpha: 0.9),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          IconButton(
            tooltip: l10n.zoomOut,
            iconSize: 20,
            visualDensity: VisualDensity.compact,
            onPressed: scale > 1.01 ? controller.zoomOut : null,
            icon: const Icon(Icons.remove),
          ),
          Tooltip(
            message: l10n.fitToWindow,
            child: InkWell(
              customBorder: const StadiumBorder(),
              onTap: controller.zoomFit,
              child: SizedBox(
                width: 52,
                height: 36,
                child: Center(
                  child: Text(
                    scale <= 1.01 ? l10n.fitShort : '${(scale * 100).round()}%',
                    style: theme.textTheme.labelLarge?.copyWith(
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                ),
              ),
            ),
          ),
          IconButton(
            tooltip: l10n.zoomIn,
            iconSize: 20,
            visualDensity: VisualDensity.compact,
            onPressed: scale < ZoomableMedia.maxScale - 0.01
                ? controller.zoomIn
                : null,
            icon: const Icon(Icons.add),
          ),
        ],
      ),
    );
  }
}

/// A 48 dp tonal circle beside the picture that pages to the previous or
/// next one.
class _Arrow extends StatelessWidget {
  final bool next;
  final ImageViewerController controller;

  const _Arrow({required this.next, required this.controller});

  @override
  Widget build(BuildContext context) {
    final l10n = L10n.of(context);
    return IconButton.filledTonal(
      tooltip: next ? l10n.next : l10n.previous,
      style: IconButton.styleFrom(fixedSize: const Size.square(48)),
      onPressed: next ? controller.nextImage : controller.prevImage,
      icon: Icon(next ? Icons.chevron_right : Icons.chevron_left, size: 28),
    );
  }
}

/// The chat's media in a row of thumbnails, the one shown outlined. The row
/// is centred in the window while it fits; a longer one scrolls, keeping
/// the one shown in view. A click shows that one.
class ViewerFilmstrip extends StatefulWidget {
  final ImageViewerController controller;

  /// Wraps the thumbnails so the mouse on them holds the bars up.
  final Widget Function(Widget thumbnails) hover;

  const ViewerFilmstrip(this.controller, {required this.hover, super.key});

  static const size = 56.0;
  static const gap = 4.0;
  static const height = 76.0;
  static const margin = 16.0;

  @override
  State<ViewerFilmstrip> createState() => _ViewerFilmstripState();
}

class _ViewerFilmstripState extends State<ViewerFilmstrip> {
  ScrollController? _scroll;
  int? _shown;

  @override
  void dispose() {
    _scroll?.dispose();
    super.dispose();
  }

  /// Scrolls a row too long for the window, by [overflow], to the one shown:
  /// it starts there, and glides to each one paged to.
  ScrollController _follow(double viewport, double overflow) {
    final index = widget.controller.currentIndex;
    const step = ViewerFilmstrip.size + ViewerFilmstrip.gap;
    final target =
        (ViewerFilmstrip.margin +
                index * step +
                ViewerFilmstrip.size / 2 -
                viewport / 2)
            .clamp(0.0, overflow);
    final shown = _shown;
    _shown = index;
    final scroll = _scroll ??= ScrollController(initialScrollOffset: target);
    if (shown == null || shown == index) return scroll;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!scroll.hasClients) return;
      scroll.animateTo(
        target,
        duration: FluffyThemes.animationDuration,
        curve: FluffyThemes.animationCurve,
      );
    });
    return scroll;
  }

  @override
  Widget build(BuildContext context) {
    final controller = widget.controller;
    final count = controller.allEvents.length;
    final thumbs = [
      for (var i = 0; i < count; i++)
        Padding(
          padding: EdgeInsets.only(
            right: i < count - 1 ? ViewerFilmstrip.gap : 0,
          ),
          child: _Thumb(
            event: controller.allEvents[i],
            current: i == controller.currentIndex,
            onTap: () => controller.jumpTo(i),
          ),
        ),
    ];
    return SizedBox(
      key: const ValueKey('viewer-filmstrip'),
      height: ViewerFilmstrip.height,
      child: LayoutBuilder(
        builder: (context, constraints) {
          final width =
              count * ViewerFilmstrip.size + (count - 1) * ViewerFilmstrip.gap;
          final overflow =
              width + 2 * ViewerFilmstrip.margin - constraints.maxWidth;
          if (overflow <= 0) {
            return Center(
              child: widget.hover(
                Row(
                  key: const ValueKey('viewer-filmstrip-row'),
                  mainAxisSize: MainAxisSize.min,
                  children: thumbs,
                ),
              ),
            );
          }
          return ListView(
            controller: _follow(constraints.maxWidth, overflow),
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(
              horizontal: ViewerFilmstrip.margin,
              vertical: (ViewerFilmstrip.height - ViewerFilmstrip.size) / 2,
            ),
            children: thumbs,
          );
        },
      ),
    );
  }
}

/// One thumbnail of the filmstrip, a video's with its length.
class _Thumb extends StatelessWidget {
  final Event event;
  final bool current;
  final VoidCallback onTap;

  const _Thumb({
    required this.event,
    required this.current,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final video = event.messageType == MessageTypes.Video;
    // The event states a video's length in milliseconds.
    final millis = (event.infoMap['duration'] as num?)?.round();
    final length = millis == null ? null : millis ~/ 1000;
    return Semantics(
      selected: current,
      button: true,
      child: GestureDetector(
        onTap: onTap,
        child: MouseRegion(
          cursor: SystemMouseCursors.click,
          child: AnimatedContainer(
            duration: FluffyThemes.animationDuration,
            curve: FluffyThemes.animationCurve,
            width: ViewerFilmstrip.size,
            height: ViewerFilmstrip.size,
            padding: const EdgeInsets.all(3),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(12),
              border: Border.all(
                color: current ? theme.colorScheme.primary : Colors.transparent,
                width: 2,
              ),
            ),
            child: ClipRRect(
              // 12 outside less the 3 inset keeps the corners concentric.
              borderRadius: BorderRadius.circular(9),
              child: Stack(
                fit: StackFit.expand,
                children: [
                  Opacity(
                    opacity: current ? 1 : 0.72,
                    child: !video || event.hasThumbnail
                        ? MxcImage(
                            event: event,
                            width: ViewerFilmstrip.size,
                            height: ViewerFilmstrip.size,
                            fit: BoxFit.cover,
                            isThumbnail: true,
                            placeholder: (_) => ColoredBox(
                              color: theme.colorScheme.surfaceContainerHigh,
                            ),
                          )
                        : ColoredBox(
                            color: theme.colorScheme.surfaceContainerHigh,
                          ),
                  ),
                  if (video)
                    Positioned(
                      right: 3,
                      bottom: 3,
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 4,
                          vertical: 1,
                        ),
                        decoration: BoxDecoration(
                          color: Colors.black.withValues(alpha: 0.6),
                          borderRadius: BorderRadius.circular(4),
                        ),
                        child: length == null
                            ? const Icon(
                                Icons.play_arrow_rounded,
                                color: Colors.white,
                                size: 14,
                              )
                            : Text(
                                '${length ~/ 60}:'
                                '${(length % 60).toString().padLeft(2, '0')}',
                                style: theme.textTheme.labelSmall?.copyWith(
                                  color: Colors.white,
                                  fontFeatures: const [
                                    FontFeature.tabularFigures(),
                                  ],
                                ),
                              ),
                      ),
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
