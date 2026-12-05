// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:fluffychat/utils/platform_infos.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:matrix/matrix.dart';
import 'package:window_manager/window_manager.dart';

/// A window button GTK names in `gtk-decoration-layout`.
enum WindowControl { minimize, maximize, close }

/// Which window buttons a title bar shows at its start and at its end, as
/// the desktop's `gtk-decoration-layout` setting lists them: names before
/// the colon go at the start, the rest at the end, so
/// `appmenu:minimize,maximize,close` puts the three buttons at the end and
/// `close,minimize,maximize:` at the start. Names other than the three
/// buttons (`icon`, `menu`, `appmenu`, `spacer`) have nothing to show in
/// Seam's bar and are left out.
@immutable
class WindowControlLayout {
  final List<WindowControl> start;
  final List<WindowControl> end;

  const WindowControlLayout({this.start = const [], this.end = const []});

  /// GTK's own default for `gtk-decoration-layout`.
  static const gtkDefault = WindowControlLayout(
    end: [WindowControl.minimize, WindowControl.maximize, WindowControl.close],
  );

  factory WindowControlLayout.parse(String layout) {
    final sides = layout.split(':');
    List<WindowControl> controls(String side) => [
      for (final name in side.split(','))
        ?WindowControl.values.where((c) => c.name == name.trim()).firstOrNull,
    ];
    return WindowControlLayout(
      start: controls(sides.first),
      end: sides.length > 1 ? controls(sides[1]) : const [],
    );
  }

  @override
  bool operator ==(Object other) =>
      other is WindowControlLayout &&
      listEquals(other.start, start) &&
      listEquals(other.end, end);

  @override
  int get hashCode => Object.hash(Object.hashAll(start), Object.hashAll(end));
}

/// What a click on the empty parts of a title bar does, as GTK's
/// `gtk-titlebar-double-click`, `-middle-click` and `-right-click` settings
/// name it. GTK itself acts on these five and ignores any other value.
enum TitleBarAction {
  toggleMaximize('toggle-maximize'),
  minimize('minimize'),
  lower('lower'),
  menu('menu'),
  none('none');

  final String gtkName;

  const TitleBarAction(this.gtkName);

  static TitleBarAction parse(String name) =>
      values.where((a) => a.gtkName == name).firstOrNull ?? none;
}

/// The desktop's title bar settings, read from GTK by the runner
/// (`linux/title_bar.cc`).
@immutable
class LinuxTitleBarSettings {
  final WindowControlLayout layout;
  final TitleBarAction doubleClick;
  final TitleBarAction middleClick;
  final TitleBarAction rightClick;

  const LinuxTitleBarSettings({
    this.layout = WindowControlLayout.gtkDefault,
    this.doubleClick = TitleBarAction.toggleMaximize,
    this.middleClick = TitleBarAction.none,
    this.rightClick = TitleBarAction.menu,
  });

  factory LinuxTitleBarSettings.fromChannel(Map<Object?, Object?> map) =>
      LinuxTitleBarSettings(
        layout: WindowControlLayout.parse(
          map['gtk-decoration-layout'] as String? ?? '',
        ),
        doubleClick: TitleBarAction.parse(
          map['gtk-titlebar-double-click'] as String? ?? '',
        ),
        middleClick: TitleBarAction.parse(
          map['gtk-titlebar-middle-click'] as String? ?? '',
        ),
        rightClick: TitleBarAction.parse(
          map['gtk-titlebar-right-click'] as String? ?? '',
        ),
      );

  @override
  bool operator ==(Object other) =>
      other is LinuxTitleBarSettings &&
      other.layout == layout &&
      other.doubleClick == doubleClick &&
      other.middleClick == middleClick &&
      other.rightClick == rightClick;

  @override
  int get hashCode => Object.hash(layout, doubleClick, middleClick, rightClick);
}

/// Seam's header as the window's title bar on a Linux desktop whose windows
/// decorate themselves (GNOME): the runner gives the window no GTK title
/// bar (`linux/my_application.cc`), and the app's title bar
/// (`WindowsChrome`) draws the window buttons the desktop's settings ask
/// for, in GNOME's style ([LinuxWindowControls]). On a desktop whose window
/// manager draws title bars (KDE Plasma, most X11 window managers) [drawn]
/// stays false and the app draws none.
abstract final class LinuxTitleBar {
  static const _channel = MethodChannel('dev.seam/title_bar');

  static bool _drawn = false;

  /// Whether the app draws the window's title bar.
  static bool get drawn => debugDrawn ?? _drawn;

  /// Stands in for [drawn] in tests.
  @visibleForTesting
  static bool? debugDrawn;

  /// The desktop's title bar settings, kept up to date as they change.
  static final settings = ValueNotifier(const LinuxTitleBarSettings());

  /// Asks the runner how the window is decorated. Before the first frame:
  /// the app's layout depends on it.
  static Future<void> init() async {
    if (!PlatformInfos.isLinux) return;
    try {
      final map = await _channel.invokeMapMethod<Object?, Object?>(
        'decorations',
      );
      if (map == null) return;
      _drawn = map['clientSide'] == true;
      if (!_drawn) return;
      settings.value = LinuxTitleBarSettings.fromChannel(map);
      _channel.setMethodCallHandler((call) async {
        if (call.method == 'decorationsChanged') {
          settings.value = LinuxTitleBarSettings.fromChannel(
            call.arguments as Map<Object?, Object?>,
          );
        }
      });
      await windowManager.ensureInitialized();
    } catch (e, s) {
      Logs().w('Unable to read the window decorations', e, s);
    }
  }

  static Future<void> toggleMaximize() async {
    if (await windowManager.isMaximized()) {
      await windowManager.unmaximize();
    } else {
      await windowManager.maximize();
    }
  }

  /// Does what [action] names to the window.
  static Future<void> run(TitleBarAction action) async {
    try {
      switch (action) {
        case TitleBarAction.toggleMaximize:
          await toggleMaximize();
        case TitleBarAction.minimize:
          await windowManager.minimize();
        case TitleBarAction.lower:
          await _channel.invokeMethod('lower');
        case TitleBarAction.menu:
          await _channel.invokeMethod('showWindowMenu');
        case TitleBarAction.none:
          break;
      }
    } catch (e, s) {
      Logs().w('Unable to run the title bar action ${action.gtkName}', e, s);
    }
  }
}

/// Moves the window when dragged, and runs the desktop's title bar actions
/// for a double, middle or right click (see [LinuxTitleBarSettings]): the
/// empty parts of the app's title bar on Linux.
class LinuxTitleBarArea extends StatelessWidget {
  final Widget child;

  const LinuxTitleBarArea({required this.child, super.key});

  @override
  Widget build(BuildContext context) {
    final settings = LinuxTitleBar.settings;
    return GestureDetector(
      behavior: HitTestBehavior.translucent,
      onPanStart: (_) => windowManager.startDragging(),
      onDoubleTap: () => LinuxTitleBar.run(settings.value.doubleClick),
      onTertiaryTapUp: (_) => LinuxTitleBar.run(settings.value.middleClick),
      onSecondaryTapUp: (_) => LinuxTitleBar.run(settings.value.rightClick),
      child: child,
    );
  }
}

/// The window buttons GNOME draws at one end of a header bar, for the
/// buttons [controls] the desktop's layout puts there: round, 24 across,
/// with the 16 pixel symbolic glyph, a faint fill of the text colour at
/// rest that darkens on hover and press (libadwaita's `windowcontrols`
/// style), [spacing] apart.
class LinuxWindowControls extends StatefulWidget {
  final List<WindowControl> controls;

  /// Whether they sit on a dark page rather than on the app's surface, as
  /// over a sign-in step: light glyphs in either theme.
  final bool onDark;

  const LinuxWindowControls({
    required this.controls,
    this.onDark = false,
    super.key,
  });

  /// Width of each button: the 24 circle and 5 of padding on each side.
  static const double buttonExtent = 34;

  /// Space between the buttons.
  static const double spacing = 3;

  /// Space between the outermost button and the window's edge: the header
  /// bar's padding.
  static const double edgeInset = 7;

  /// The width [controls] take at one end of the bar, the edge inset
  /// included; nothing when there are none.
  static double widthOf(List<WindowControl> controls) => controls.isEmpty
      ? 0
      : edgeInset +
            controls.length * buttonExtent +
            (controls.length - 1) * spacing;

  @override
  State<LinuxWindowControls> createState() => _LinuxWindowControlsState();
}

class _LinuxWindowControlsState extends State<LinuxWindowControls>
    with WindowListener {
  bool _maximized = false;

  @override
  void initState() {
    super.initState();
    windowManager.addListener(this);
    _readMaximized();
  }

  Future<void> _readMaximized() async {
    try {
      final maximized = await windowManager.isMaximized();
      if (mounted) setState(() => _maximized = maximized);
    } catch (e, s) {
      Logs().w('Unable to read whether the window is maximized', e, s);
    }
  }

  @override
  void dispose() {
    windowManager.removeListener(this);
    super.dispose();
  }

  @override
  void onWindowMaximize() => setState(() => _maximized = true);

  @override
  void onWindowUnmaximize() => setState(() => _maximized = false);

  @override
  Widget build(BuildContext context) {
    final children = <Widget>[];
    for (final control in widget.controls) {
      if (children.isNotEmpty) {
        children.add(const SizedBox(width: LinuxWindowControls.spacing));
      }
      children.add(switch (control) {
        WindowControl.minimize => _GnomeWindowButton(
          glyph: _GnomeGlyph.minimize,
          onPressed: windowManager.minimize,
          onDark: widget.onDark,
        ),
        WindowControl.maximize => _GnomeWindowButton(
          glyph: _maximized ? _GnomeGlyph.restore : _GnomeGlyph.maximize,
          onPressed: LinuxTitleBar.toggleMaximize,
          onDark: widget.onDark,
        ),
        WindowControl.close => _GnomeWindowButton(
          glyph: _GnomeGlyph.close,
          onPressed: windowManager.close,
          onDark: widget.onDark,
        ),
      });
    }
    return Row(mainAxisSize: MainAxisSize.min, children: children);
  }
}

enum _GnomeGlyph { minimize, maximize, restore, close }

class _GnomeWindowButton extends StatefulWidget {
  final _GnomeGlyph glyph;
  final VoidCallback onPressed;
  final bool onDark;

  const _GnomeWindowButton({
    required this.glyph,
    required this.onPressed,
    required this.onDark,
  });

  @override
  State<_GnomeWindowButton> createState() => _GnomeWindowButtonState();
}

class _GnomeWindowButtonState extends State<_GnomeWindowButton> {
  bool _hovered = false;
  bool _pressed = false;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final color = widget.onDark ? Colors.white : theme.colorScheme.onSurface;
    // libadwaita's button colours: the text colour at 10% at rest, 15% on
    // hover and 30% while pressed.
    final fill = color.withValues(
      alpha: _pressed
          ? 0.3
          : _hovered
          ? 0.15
          : 0.1,
    );
    return MouseRegion(
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() {
        _hovered = false;
        _pressed = false;
      }),
      child: GestureDetector(
        onTapDown: (_) => setState(() => _pressed = true),
        onTapCancel: () => setState(() => _pressed = false),
        onTapUp: (_) => setState(() => _pressed = false),
        onTap: widget.onPressed,
        child: SizedBox.square(
          dimension: LinuxWindowControls.buttonExtent,
          child: Center(
            child: Container(
              width: 24,
              height: 24,
              decoration: BoxDecoration(color: fill, shape: BoxShape.circle),
              alignment: Alignment.center,
              child: CustomPaint(
                size: const Size.square(16),
                painter: _GnomeGlyphPainter(widget.glyph, color),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// The Adwaita symbolic window glyphs, on their 16 by 16 grid: a bar 8
/// wide and 2 high at the bottom, an 8 by 8 square with a 2 thick edge, a
/// 6 by 6 one, and a cross 8 across with 2 thick strokes.
class _GnomeGlyphPainter extends CustomPainter {
  final _GnomeGlyph glyph;
  final Color color;

  const _GnomeGlyphPainter(this.glyph, this.color);

  @override
  void paint(Canvas canvas, Size size) {
    final fill = Paint()
      ..color = color
      ..isAntiAlias = true;
    final stroke = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2
      ..isAntiAlias = true;
    switch (glyph) {
      case _GnomeGlyph.minimize:
        canvas.drawRect(const Rect.fromLTWH(4, 10, 8, 2), fill);
      case _GnomeGlyph.maximize:
        canvas.drawRect(const Rect.fromLTRB(5, 5, 11, 11), stroke);
      case _GnomeGlyph.restore:
        canvas.drawRect(const Rect.fromLTRB(6, 6, 10, 10), stroke);
      case _GnomeGlyph.close:
        final cross = Paint()
          ..color = color
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2
          ..strokeCap = StrokeCap.butt
          ..isAntiAlias = true;
        canvas
          ..drawLine(const Offset(4.7, 4.7), const Offset(11.3, 11.3), cross)
          ..drawLine(const Offset(11.3, 4.7), const Offset(4.7, 11.3), cross);
    }
  }

  @override
  bool shouldRepaint(_GnomeGlyphPainter oldDelegate) =>
      glyph != oldDelegate.glyph || color != oldDelegate.color;
}
