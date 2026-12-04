// SPDX-FileCopyrightText: 2019-Present Christian Kußowski
// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';
import 'dart:ffi';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:async/async.dart';
import 'package:ffi/ffi.dart';
import 'package:fluffychat/config/setting_keys.dart';
import 'package:fluffychat/config/themes.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pages/chat_list/chat_filter_menu.dart';
import 'package:fluffychat/pages/chat_list/header_menu.dart';
import 'package:fluffychat/pages/chat_list/search_open_motion.dart';
import 'package:fluffychat/pages/chat_list/title_bar_search.dart';
import 'package:fluffychat/utils/linux_title_bar.dart';
import 'package:fluffychat/utils/platform_infos.dart';
import 'package:fluffychat/utils/windows_package.dart';
import 'package:fluffychat/utils/windows_startup_entry.dart';
import 'package:fluffychat/widgets/matrix.dart';
import 'package:material_ui/material_ui.dart';
import 'package:matrix/matrix.dart' hide Result;
import 'package:screen_retriever/screen_retriever.dart';
import 'package:tray_manager/tray_manager.dart' as tray;
import 'package:window_manager/window_manager.dart';

/// Title bar colours and the taskbar unread badge, set through Win32 over FFI
/// so that the runner in `windows/` can stay a stock Flutter template.
abstract final class WindowsShell {
  static final _user32 = DynamicLibrary.open('user32.dll');
  static final _gdi32 = DynamicLibrary.open('gdi32.dll');
  static final _kernel32 = DynamicLibrary.open('kernel32.dll');
  static final _ole32 = DynamicLibrary.open('ole32.dll');
  static final _dwmapi = DynamicLibrary.open('dwmapi.dll');

  static final _findWindowEx = _user32
      .lookupFunction<
        Pointer Function(Pointer, Pointer, Pointer<Utf16>, Pointer<Utf16>),
        Pointer Function(Pointer, Pointer, Pointer<Utf16>, Pointer<Utf16>)
      >('FindWindowExW');
  static final _getWindowThreadProcessId = _user32
      .lookupFunction<
        Uint32 Function(Pointer, Pointer<Uint32>),
        int Function(Pointer, Pointer<Uint32>)
      >('GetWindowThreadProcessId');
  static final _getCurrentProcessId = _kernel32
      .lookupFunction<Uint32 Function(), int Function()>('GetCurrentProcessId');
  static final _dwmSetWindowAttribute = _dwmapi
      .lookupFunction<
        Int32 Function(Pointer, Uint32, Pointer, Uint32),
        int Function(Pointer, int, Pointer, int)
      >('DwmSetWindowAttribute');
  static final _coInitializeEx = _ole32
      .lookupFunction<
        Int32 Function(Pointer, Uint32),
        int Function(Pointer, int)
      >('CoInitializeEx');
  static final _coCreateInstance = _ole32
      .lookupFunction<
        Int32 Function(
          Pointer<_Guid>,
          Pointer,
          Uint32,
          Pointer<_Guid>,
          Pointer<Pointer>,
        ),
        int Function(
          Pointer<_Guid>,
          Pointer,
          int,
          Pointer<_Guid>,
          Pointer<Pointer>,
        )
      >('CoCreateInstance');
  static final _createDibSection = _gdi32
      .lookupFunction<
        Pointer Function(
          Pointer,
          Pointer<_BitmapInfoHeader>,
          Uint32,
          Pointer<Pointer>,
          Pointer,
          Uint32,
        ),
        Pointer Function(
          Pointer,
          Pointer<_BitmapInfoHeader>,
          int,
          Pointer<Pointer>,
          Pointer,
          int,
        )
      >('CreateDIBSection');
  static final _createBitmap = _gdi32
      .lookupFunction<
        Pointer Function(Int32, Int32, Uint32, Uint32, Pointer),
        Pointer Function(int, int, int, int, Pointer)
      >('CreateBitmap');
  static final _deleteObject = _gdi32
      .lookupFunction<Int32 Function(Pointer), int Function(Pointer)>(
        'DeleteObject',
      );
  static final _createIconIndirect = _user32
      .lookupFunction<
        Pointer Function(Pointer<_IconInfo>),
        Pointer Function(Pointer<_IconInfo>)
      >('CreateIconIndirect');
  static final _destroyIcon = _user32
      .lookupFunction<Int32 Function(Pointer), int Function(Pointer)>(
        'DestroyIcon',
      );

  static const _dwmwaUseImmersiveDarkMode = 20;
  static const _dwmwaCaptionColor = 35;
  static const _dwmwaTextColor = 36;

  // Slot numbers in the ITaskbarList3 vtable (IUnknown takes 0 to 2).
  static const _vtHrInit = 3;
  static const _vtSetOverlayIcon = 18;

  static const _badgeSize = 32;

  static Pointer? _hwnd;
  static Pointer<Pointer<IntPtr>>? _taskbar;
  static Pointer? _overlayIcon;
  static String? _lastCaption;
  static String? _lastBadge;

  static Pointer get _window {
    final cached = _hwnd;
    if (cached != null && cached.address != 0) return cached;
    final className = 'FLUTTER_RUNNER_WIN32_WINDOW'.toNativeUtf16();
    final pid = calloc<Uint32>();
    final ownPid = _getCurrentProcessId();
    var hwnd = Pointer.fromAddress(0);
    try {
      while (true) {
        hwnd = _findWindowEx(nullptr, hwnd, className, nullptr);
        if (hwnd.address == 0) break;
        _getWindowThreadProcessId(hwnd, pid);
        if (pid.value == ownPid) break;
      }
    } finally {
      calloc.free(className);
      calloc.free(pid);
    }
    return _hwnd = hwnd;
  }

  /// Matches the native caption to the app's top surface. The caption colour
  /// takes effect on Windows 11; Windows 10 only honours the dark mode flag.
  static void setTitleBarColors({
    required Brightness brightness,
    required Color caption,
    required Color text,
  }) {
    final key = '$brightness ${caption.toARGB32()} ${text.toARGB32()}';
    if (key == _lastCaption) return;
    final hwnd = _window;
    if (hwnd.address == 0) return;
    _lastCaption = key;

    final value = calloc<Uint32>();
    try {
      value.value = brightness == Brightness.dark ? 1 : 0;
      _dwmSetWindowAttribute(hwnd, _dwmwaUseImmersiveDarkMode, value, 4);
      value.value = _colorRef(caption);
      _dwmSetWindowAttribute(hwnd, _dwmwaCaptionColor, value, 4);
      value.value = _colorRef(text);
      _dwmSetWindowAttribute(hwnd, _dwmwaTextColor, value, 4);
    } finally {
      calloc.free(value);
    }
  }

  /// Shows [count] as an overlay badge on the taskbar button, or clears it
  /// when [count] is zero.
  static Future<void> setTaskbarBadge(
    int count, {
    required Color background,
    required Color foreground,
  }) async {
    final label = count <= 0 ? '' : (count > 99 ? '99+' : '$count');
    final key = '$label ${background.toARGB32()} ${foreground.toARGB32()}';
    if (key == _lastBadge) return;
    _lastBadge = key;

    final taskbar = _taskbarList;
    final hwnd = _window;
    if (taskbar == null || hwnd.address == 0) return;

    final icon = label.isEmpty
        ? nullptr
        : await _badgeIcon(label, background, foreground);

    final description = label.toNativeUtf16();
    try {
      final setOverlayIcon = _vtable(taskbar, _vtSetOverlayIcon)
          .cast<
            NativeFunction<
              Int32 Function(Pointer, Pointer, Pointer, Pointer<Utf16>)
            >
          >()
          .asFunction<
            int Function(Pointer, Pointer, Pointer, Pointer<Utf16>)
          >();
      setOverlayIcon(taskbar, hwnd, icon, description);
    } finally {
      calloc.free(description);
    }

    final previous = _overlayIcon;
    if (previous != null) _destroyIcon(previous);
    _overlayIcon = icon.address == 0 ? null : icon;
  }

  static Pointer<Pointer<IntPtr>>? get _taskbarList {
    final cached = _taskbar;
    if (cached != null) return cached;

    // The runner initialises COM on the platform thread already; this covers
    // the case where Dart runs on a separate UI thread. A mode mismatch here
    // is harmless.
    _coInitializeEx(nullptr, 2 /* COINIT_APARTMENTTHREADED */);

    final clsid = _Guid.allocate('56FDF344-FD6D-11D0-958A-006097C9A090');
    final iid = _Guid.allocate('EA1AFB91-9E28-4B86-90E9-9E9F8A5EEFAF');
    final out = calloc<Pointer>();
    try {
      final hr = _coCreateInstance(
        clsid,
        nullptr,
        1 /* CLSCTX_INPROC_SERVER */,
        iid,
        out,
      );
      if (hr < 0) {
        Logs().w(
          'Unable to create ITaskbarList3: 0x${hr.toUnsigned(32).toRadixString(16)}',
        );
        return null;
      }
      final taskbar = out.value.cast<Pointer<IntPtr>>();
      final hrInit = _vtable(taskbar, _vtHrInit)
          .cast<NativeFunction<Int32 Function(Pointer)>>()
          .asFunction<int Function(Pointer)>();
      hrInit(taskbar);
      return _taskbar = taskbar;
    } finally {
      calloc.free(clsid);
      calloc.free(iid);
      calloc.free(out);
    }
  }

  static Pointer _vtable(Pointer<Pointer<IntPtr>> object, int slot) =>
      Pointer.fromAddress(object.value[slot]);

  static int _colorRef(Color color) =>
      ((color.b * 255).round() << 16) |
      ((color.g * 255).round() << 8) |
      (color.r * 255).round();

  static Future<Pointer> _badgeIcon(
    String label,
    Color background,
    Color foreground,
  ) async {
    const size = _badgeSize;
    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder);
    canvas.drawCircle(
      const Offset(size / 2, size / 2),
      size / 2,
      Paint()
        ..color = background
        ..isAntiAlias = true,
    );
    final painter = TextPainter(
      text: TextSpan(
        text: label,
        style: TextStyle(
          color: foreground,
          fontSize: label.length > 2 ? 12 : (label.length > 1 ? 16 : 20),
          fontWeight: FontWeight.w700,
          height: 1,
        ),
      ),
      textDirection: TextDirection.ltr,
    )..layout();
    painter.paint(
      canvas,
      Offset((size - painter.width) / 2, (size - painter.height) / 2),
    );
    painter.dispose();
    final image = await recorder.endRecording().toImage(size, size);
    final rgba = (await image.toByteData(
      format: ui.ImageByteFormat.rawStraightRgba,
    ))!;
    image.dispose();

    final header = calloc<_BitmapInfoHeader>();
    final bits = calloc<Pointer>();
    final info = calloc<_IconInfo>();
    try {
      header.ref
        ..biSize = sizeOf<_BitmapInfoHeader>()
        ..biWidth = size
        ..biHeight =
            -size // Negative height makes the DIB top-down.
        ..biPlanes = 1
        ..biBitCount = 32;
      final color = _createDibSection(nullptr, header, 0, bits, nullptr, 0);
      final mask = _createBitmap(size, size, 1, 1, nullptr);

      final pixels = bits.value.cast<Uint8>().asTypedList(size * size * 4);
      final source = rgba.buffer.asUint8List(
        rgba.offsetInBytes,
        size * size * 4,
      );
      for (var i = 0; i < source.length; i += 4) {
        pixels[i] = source[i + 2];
        pixels[i + 1] = source[i + 1];
        pixels[i + 2] = source[i];
        pixels[i + 3] = source[i + 3];
      }

      info.ref
        ..fIcon = 1
        ..hbmMask = mask
        ..hbmColor = color;
      final icon = _createIconIndirect(info);
      _deleteObject(color);
      _deleteObject(mask);
      return icon;
    } finally {
      calloc.free(header);
      calloc.free(bits);
      calloc.free(info);
    }
  }
}

final class _Guid extends Struct {
  @Uint32()
  external int data1;
  @Uint16()
  external int data2;
  @Uint16()
  external int data3;
  @Array(8)
  external Array<Uint8> data4;

  static Pointer<_Guid> allocate(String text) {
    final hex = text.replaceAll('-', '');
    final guid = calloc<_Guid>();
    guid.ref
      ..data1 = int.parse(hex.substring(0, 8), radix: 16)
      ..data2 = int.parse(hex.substring(8, 12), radix: 16)
      ..data3 = int.parse(hex.substring(12, 16), radix: 16);
    for (var i = 0; i < 8; i++) {
      guid.ref.data4[i] = int.parse(
        hex.substring(16 + i * 2, 18 + i * 2),
        radix: 16,
      );
    }
    return guid;
  }
}

final class _BitmapInfoHeader extends Struct {
  @Uint32()
  external int biSize;
  @Int32()
  external int biWidth;
  @Int32()
  external int biHeight;
  @Uint16()
  external int biPlanes;
  @Uint16()
  external int biBitCount;
  @Uint32()
  external int biCompression;
  @Uint32()
  external int biSizeImage;
  @Int32()
  external int biXPelsPerMeter;
  @Int32()
  external int biYPelsPerMeter;
  @Uint32()
  external int biClrUsed;
  @Uint32()
  external int biClrImportant;
}

final class _IconInfo extends Struct {
  @Int32()
  external int fIcon;
  @Uint32()
  external int xHotspot;
  @Uint32()
  external int yHotspot;
  external Pointer hbmMask;
  external Pointer hbmColor;
}

/// Keeps the native title bar in step with the current theme.
class WindowsTitleBarSync extends StatelessWidget {
  final Widget child;

  const WindowsTitleBarSync({required this.child, super.key});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    WidgetsBinding.instance.addPostFrameCallback(
      (_) => WindowsShell.setTitleBarColors(
        brightness: theme.brightness,
        caption: theme.colorScheme.surface,
        text: theme.colorScheme.onSurface,
      ),
    );
    return child;
  }
}

/// Shows [unreadChats] on the taskbar in the same colours as in-app badges.
Future<void> updateWindowsTaskbarBadge(BuildContext context, int unreadChats) {
  final colors = Theme.of(context).colorScheme;
  return WindowsShell.setTaskbarBadge(
    unreadChats,
    background: colors.primary,
    foreground: colors.onPrimary,
  );
}

/// Asks the Linux runner whether the app draws the window's title bar, and
/// how (see [LinuxTitleBar.init]).
Future<void> initLinuxTitleBar() => LinuxTitleBar.init();

/// Window placement, the tray icon, close to tray and launch at login.
abstract final class WindowsDesktop {
  /// Passed by the login entry, and by the packaged build's startup task,
  /// so the app starts in the tray.
  static const startHiddenArgument = '--hidden';

  static const _runKey = r'Software\Microsoft\Windows\CurrentVersion\Run';
  static const _runValueName = seamRunValueName;

  /// The needle-free glyph in two tones: white with a fainter upper half on
  /// the dark taskbar, Seam's cobalt with a lighter cobalt upper half on a
  /// light one.
  static const _trayIcon = 'assets/seam/tray_icon.ico';
  static const _trayIconLightTaskbar =
      'assets/seam/tray_icon_light_taskbar.ico';

  static final _advapi32 = DynamicLibrary.open('advapi32.dll');
  static final _regSetKeyValue = _advapi32
      .lookupFunction<
        Int32 Function(
          IntPtr,
          Pointer<Utf16>,
          Pointer<Utf16>,
          Uint32,
          Pointer,
          Uint32,
        ),
        int Function(int, Pointer<Utf16>, Pointer<Utf16>, int, Pointer, int)
      >('RegSetKeyValueW');
  static final _regDeleteKeyValue = _advapi32
      .lookupFunction<
        Int32 Function(IntPtr, Pointer<Utf16>, Pointer<Utf16>),
        int Function(int, Pointer<Utf16>, Pointer<Utf16>)
      >('RegDeleteKeyValueW');
  static final _regGetValue = _advapi32
      .lookupFunction<
        Int32 Function(
          IntPtr,
          Pointer<Utf16>,
          Pointer<Utf16>,
          Uint32,
          Pointer<Uint32>,
          Pointer,
          Pointer<Uint32>,
        ),
        int Function(
          int,
          Pointer<Utf16>,
          Pointer<Utf16>,
          int,
          Pointer<Uint32>,
          Pointer,
          Pointer<Uint32>,
        )
      >('RegGetValueW');
  static const _rrfRtRegDword = 0x10;
  static const _hkeyCurrentUser = 0x80000001;

  /// Whether the taskbar uses the light theme (Settings > Personalization >
  /// Colors > "Choose your default Windows mode"); false when unset.
  static bool _taskbarIsLight() {
    final subKey =
        r'Software\Microsoft\Windows\CurrentVersion\Themes\Personalize'
            .toNativeUtf16();
    final name = 'SystemUsesLightTheme'.toNativeUtf16();
    final data = calloc<Uint32>();
    final size = calloc<Uint32>()..value = 4;
    try {
      final result = _regGetValue(
        _hkeyCurrentUser,
        subKey,
        name,
        _rrfRtRegDword,
        nullptr,
        data,
        size,
      );
      return result == 0 && data.value != 0;
    } finally {
      calloc
        ..free(subKey)
        ..free(name)
        ..free(data)
        ..free(size);
    }
  }

  static const _regSz = 1;

  /// Restores the window, sets up the tray and shows the window unless the
  /// app was launched at login. The runner creates the window hidden, so
  /// nothing appears before its saved bounds are applied.
  static Future<void> init(List<String> args, L10n l10n) async {
    try {
      await windowManager.ensureInitialized();
      // The app draws its own title bar and window buttons (WindowsChrome),
      // so Windows keeps only the resizable frame.
      await windowManager.setTitleBarStyle(
        TitleBarStyle.hidden,
        windowButtonVisibility: false,
      );
      await _restoreBounds();
      windowManager.addListener(_WindowEvents());
      await windowManager.setPreventClose(true);
      await _initTray(l10n);
      // The packaged build starts through its startup task, which the user
      // turns on (WindowsStartupTask).
      if (!WindowsPackage.isPackaged) {
        // ignore: discarded_futures
        retireOldRunEntry(Platform.resolvedExecutable);
        setLaunchAtStartup(AppSettings.launchAtStartup.value);
      }
    } catch (e, s) {
      Logs().w('Unable to set up the desktop window', e, s);
    } finally {
      if (!args.contains(startHiddenArgument)) {
        WidgetsBinding.instance.addPostFrameCallback(
          (_) => windowManager.show(),
        );
      }
    }
  }

  /// Adds or removes the per-user login entry that starts the app hidden.
  ///
  /// Never in the packaged build: Windows keeps a packaged app's registry
  /// writes in a private copy the shell does not read at login, and the
  /// entry would name an install folder that changes with every update.
  static void setLaunchAtStartup(bool enabled) {
    if (WindowsPackage.isPackaged) return;
    final key = _runKey.toNativeUtf16();
    final name = _runValueName.toNativeUtf16();
    try {
      if (!enabled) {
        _regDeleteKeyValue(_hkeyCurrentUser, key, name);
        return;
      }
      final command = '"${Platform.resolvedExecutable}" $startHiddenArgument'
          .toNativeUtf16();
      try {
        _regSetKeyValue(
          _hkeyCurrentUser,
          key,
          name,
          _regSz,
          command,
          (command.length + 1) * 2,
        );
      } finally {
        calloc.free(command);
      }
    } finally {
      calloc.free(key);
      calloc.free(name);
    }
  }

  static Future<void> showWindow() async {
    await windowManager.show();
    await windowManager.focus();
  }

  static Future<void> quit() async {
    await tray.trayManager.destroy();
    await windowManager.setPreventClose(false);
    await windowManager.destroy();
  }

  static Future<void> _initTray(L10n l10n) async {
    await tray.trayManager.setIcon(
      _taskbarIsLight() ? _trayIconLightTaskbar : _trayIcon,
    );
    await tray.trayManager.setToolTip(AppSettings.applicationName.value);
    await tray.trayManager.setContextMenu(
      tray.Menu(
        items: [
          tray.MenuItem(key: 'open', label: l10n.open),
          tray.MenuItem.separator(),
          tray.MenuItem(key: 'quit', label: l10n.quit),
        ],
      ),
    );
    tray.trayManager.addListener(_TrayEvents());
  }

  static Future<void> _restoreBounds() async {
    final saved = AppSettings.windowBounds.value.split(',');
    if (saved.length != 5) return;
    final values = saved.take(4).map(double.tryParse).toList();
    if (values.any((v) => v == null)) return;
    final bounds = Rect.fromLTWH(
      values[0]!,
      values[1]!,
      values[2]!,
      values[3]!,
    );

    // A monitor that has since been unplugged would leave the window
    // off screen, so only restore bounds that overlap a current display.
    final displays = await screenRetriever.getAllDisplays();
    final onScreen = displays.any((display) {
      final origin = display.visiblePosition ?? Offset.zero;
      final size = display.visibleSize ?? display.size;
      final overlap = (origin & size).intersect(bounds);
      return overlap.width >= 100 && overlap.height >= 100;
    });
    if (!onScreen) return;

    await windowManager.setBounds(bounds);
    if (saved[4] == '1') await windowManager.maximize();
  }

  static Future<void> _saveBounds() async {
    final maximized = await windowManager.isMaximized();
    // While maximized, keep the last normal bounds so unmaximizing after a
    // restart returns to them.
    final previous = AppSettings.windowBounds.value.split(',');
    final bounds = maximized && previous.length == 5
        ? previous.take(4).join(',')
        : await windowManager.getBounds().then(
            (b) => [b.left, b.top, b.width, b.height].join(','),
          );
    await AppSettings.windowBounds.setItem('$bounds,${maximized ? 1 : 0}');
  }
}

class _WindowEvents with WindowListener {
  @override
  void onWindowClose() {
    if (AppSettings.closeToTray.value) {
      windowManager.hide();
      return;
    }
    WindowsDesktop.quit();
  }

  @override
  void onWindowMoved() => WindowsDesktop._saveBounds();

  @override
  void onWindowResized() => WindowsDesktop._saveBounds();

  @override
  void onWindowMaximize() => WindowsDesktop._saveBounds();

  @override
  void onWindowUnmaximize() => WindowsDesktop._saveBounds();
}

class _TrayEvents with tray.TrayListener {
  @override
  void onTrayIconMouseDown() => WindowsDesktop.showWindow();

  @override
  void onTrayIconRightMouseDown() => tray.trayManager.popUpContextMenu();

  @override
  void onTrayMenuItemClick(tray.MenuItem menuItem) {
    switch (menuItem.key) {
      case 'open':
        WindowsDesktop.showWindow();
      case 'quit':
        WindowsDesktop.quit();
    }
  }
}

/// The window's title bar on Windows, and on a Linux desktop whose windows
/// decorate themselves (see [LinuxTitleBar]), drawn by the app: the native
/// one is hidden (see [WindowsDesktop.init], `linux/my_application.cc`) so
/// the bar can hold the chat list's search field and account button. It is
/// [height] high: the chat list's title ("Chats", its filter menu) at the
/// left, the search field in the middle of the window while there is room
/// (see [searchWidth]), the account button and the window buttons at the
/// right. On Linux the window buttons are GNOME's, at the ends the
/// desktop's layout puts them ([LinuxWindowControls]); buttons at the start
/// sit in the window's top left corner, before the title. The bar spans the
/// window, except in column mode with no buttons at the start: then it
/// starts after the chat list's rail, which runs up beside it. With buttons
/// at the start they sit over the rail's column and the rail starts below
/// the bar.
/// Empty parts of the bar move the window, and a double click there
/// maximises or restores it (on Linux, does what the desktop's title bar
/// settings say, see [WindowMoveArea]). [child] fills the whole window,
/// with the bar's height as padding at its top.
class WindowsChrome extends StatefulWidget {
  final Widget child;

  /// Brings the chat list on screen, for a search or a click on the account
  /// button made while it is not.
  final VoidCallback showChatList;

  const WindowsChrome({
    required this.child,
    required this.showChatList,
    super.key,
  });

  static const double height = 48;

  /// Whether the app draws the window's title bar: on Windows, and on a
  /// Linux desktop whose windows decorate themselves.
  static bool get drawsTitleBar =>
      PlatformInfos.isWindows || LinuxTitleBar.drawn;

  /// How many pages cover the whole window, title bar included: the media
  /// viewer on the desktop. While any do, the bar fades out and lets the
  /// pointer through to them, and they draw the window buttons themselves.
  static final covers = ValueNotifier<int>(0);

  /// How many pages that draw their background up through the bar are the
  /// current page (see [WindowsTitleBarSeeThrough]): the sign-in steps.
  /// While any is, the bar's band is clear and the bar holds only the
  /// window buttons, drawn for the page's dark background.
  static final seeThrough = ValueNotifier<int>(0);

  /// Width of each window button. The three of them run the bar's height.
  static const double captionButtonWidth = 46;

  static const double avatarSize = 28;

  /// The width the window buttons take at the bar's start: none on
  /// Windows.
  static double get startButtonsWidth => LinuxTitleBar.drawn
      ? LinuxWindowControls.widthOf(LinuxTitleBar.settings.value.layout.start)
      : 0;

  /// Changes when the window buttons move between the bar's ends: on Linux,
  /// with the desktop's layout.
  static Listenable get buttonsChanged => LinuxTitleBar.settings;

  /// The width the window buttons take at the bar's end: Windows' three.
  static double get endButtonsWidth => LinuxTitleBar.drawn
      ? LinuxWindowControls.widthOf(LinuxTitleBar.settings.value.layout.end)
      : 3 * captionButtonWidth;

  /// From the window's right edge to the account button: the window
  /// buttons at the bar's end and 8 between.
  static double get avatarInset => endButtonsWidth + 8;

  /// The least room the title (the chat filter) gets between the bar's
  /// start, or the window buttons there, and the search field, 16 clear of
  /// each.
  static const double titleRoom = 110;

  /// Width of the search field in a window [windowWidth] wide whose bar
  /// starts [barLeft] in, after the chat list's rail in column mode, with
  /// [startInset] of window buttons at its start: 520 while that leaves it
  /// centred and 16 clear of the account button, with as much room again at
  /// the bar's start for the title, so (with no buttons at the start, as on
  /// Windows) from a window 900 wide, or 980 beside the rail; narrower with
  /// the window below that, or to leave the title its [titleRoom], down to a
  /// round button as high as the field, which it then stays. Its hints fade
  /// out as it narrows (see [TitleBarSearchField]).
  static double searchWidth(
    double windowWidth, {
    double barLeft = 0,
    double startInset = 0,
  }) {
    final end = avatarInset + avatarSize + 16;
    return math
        .min(
          windowWidth - barLeft - 2 * end,
          windowWidth - end - _searchMinLeft(barLeft, startInset),
        )
        .clamp(TitleBarSearchField.height, 520);
  }

  /// Where the search field starts in a window [windowWidth] wide, its bar
  /// [barLeft] in with [startInset] of window buttons at its start: centred
  /// on the window, unless that would leave the title less than its
  /// [titleRoom], or bring the field closer than 16 to the account button,
  /// as the round button would in a window under 412 wide.
  static double searchLeft(
    double windowWidth, {
    double barLeft = 0,
    double startInset = 0,
  }) {
    final width = searchWidth(
      windowWidth,
      barLeft: barLeft,
      startInset: startInset,
    );
    return math.min(
      math.max((windowWidth - width) / 2, _searchMinLeft(barLeft, startInset)),
      windowWidth - avatarInset - avatarSize - 16 - width,
    );
  }

  static double _searchMinLeft(double barLeft, double startInset) =>
      barLeft + startInset + 16 + titleRoom + 16;

  /// How far each edge of a window at [window] lies outside [workArea],
  /// the part of its monitor that the taskbar and docked bars leave free:
  /// the parts of the window they cover. Both are in logical pixels on the
  /// desktop.
  static EdgeInsets obscuredInsets(Rect window, Rect workArea) =>
      EdgeInsets.fromLTRB(
        math.max(0, workArea.left - window.left),
        math.max(0, workArea.top - window.top),
        math.max(0, window.right - workArea.right),
        math.max(0, window.bottom - workArea.bottom),
      );

  @override
  State<WindowsChrome> createState() => _WindowsChromeState();
}

class _WindowsChromeState extends State<WindowsChrome> with WindowListener {
  late final _search = TitleBarSearch(
    showChatList: () => widget.showChatList(),
  );

  /// The parts of the window that the taskbar covers, which menus keep
  /// clear of (see [MenuObscuredInsets]).
  EdgeInsets _obscured = EdgeInsets.zero;

  @override
  void initState() {
    super.initState();
    windowManager.addListener(this);
    _measureObscured();
  }

  /// Measures [_obscured] against the work area of the monitor that holds
  /// most of the window. A maximized window fills its work area, while its
  /// frame, which the app does not draw in, hangs past it. Not on Linux:
  /// Wayland does not tell a window where it is, and GNOME keeps windows
  /// clear of its top bar and dock.
  Future<void> _measureObscured() async {
    if (LinuxTitleBar.drawn) return;
    var obscured = EdgeInsets.zero;
    try {
      if (!await windowManager.isMaximized()) {
        final window = await windowManager.getBounds();
        final displays = await screenRetriever.getAllDisplays();
        Rect? workArea;
        var bestOverlap = 0.0;
        for (final display in displays) {
          final area =
              (display.visiblePosition ?? Offset.zero) &
              (display.visibleSize ?? display.size);
          final overlap = area.intersect(window);
          final size = overlap.isEmpty ? 0.0 : overlap.width * overlap.height;
          if (size > bestOverlap) {
            bestOverlap = size;
            workArea = area;
          }
        }
        if (workArea != null) {
          obscured = WindowsChrome.obscuredInsets(window, workArea);
        }
      }
    } catch (e, s) {
      Logs().w('Unable to measure the window against the work area', e, s);
    }
    if (mounted && obscured != _obscured) {
      setState(() => _obscured = obscured);
    }
  }

  @override
  void onWindowMoved() => _measureObscured();

  @override
  void onWindowResized() => _measureObscured();

  @override
  void onWindowMaximize() => _measureObscured();

  @override
  void onWindowUnmaximize() => _measureObscured();

  @override
  void onWindowRestore() => _measureObscured();

  @override
  void onWindowFocus() => _measureObscured();

  @override
  void dispose() {
    windowManager.removeListener(this);
    _search.dispose();
    super.dispose();
  }

  /// A menu from the bar or the chat list's header closes when the window
  /// loses focus, as Windows and GTK menus do.
  @override
  void onWindowBlur() => HeaderMenu.close();

  @override
  Widget build(BuildContext context) {
    final mediaQuery = MediaQuery.of(context);
    return TitleBarSearchScope(
      search: _search,
      child: MenuObscuredInsets(
        insets: _obscured,
        child: Stack(
          children: [
            // The app takes the whole window, with the bar as padding at its
            // top: app bars and safe areas keep clear of the bar, while the
            // chat list's rail, which ignores that padding, runs up beside it.
            Positioned.fill(
              child: MediaQuery(
                data: mediaQuery.copyWith(
                  padding: mediaQuery.padding.copyWith(
                    top: mediaQuery.padding.top + WindowsChrome.height,
                  ),
                  viewPadding: mediaQuery.viewPadding.copyWith(
                    top: mediaQuery.viewPadding.top + WindowsChrome.height,
                  ),
                ),
                child: widget.child,
              ),
            ),
            // An overlay of its own for the bar's tooltips and the search
            // field's menu, which the app's navigator below cannot host. It
            // covers the window, but only the bar takes the pointer. The
            // menus of the bar and the header open below it, so their
            // barrier does not reach the bar: it gets one of its own.
            Positioned.fill(
              child: Overlay.wrap(
                child: Align(
                  alignment: Alignment.topCenter,
                  child: ValueListenableBuilder(
                    valueListenable: WindowsChrome.covers,
                    builder: (context, covers, bar) => IgnorePointer(
                      ignoring: covers > 0,
                      child: AnimatedOpacity(
                        opacity: covers > 0 ? 0 : 1,
                        duration: FluffyThemes.animationDuration,
                        curve: FluffyThemes.animationCurve,
                        child: bar,
                      ),
                    ),
                    child: HeaderMenu.barrier(
                      child: _TitleBar(search: _search),
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Marks [child], a page that draws its background up through the title
/// bar, such as the sign-in steps: while it is the current page, the bar
/// leaves its band clear and holds only the window buttons (see
/// [WindowsChrome.seeThrough]).
class WindowsTitleBarSeeThrough extends StatefulWidget {
  final Widget child;

  const WindowsTitleBarSeeThrough({required this.child, super.key});

  @override
  State<WindowsTitleBarSeeThrough> createState() =>
      _WindowsTitleBarSeeThroughState();
}

class _WindowsTitleBarSeeThroughState extends State<WindowsTitleBarSeeThrough> {
  bool _counted = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _count(ModalRoute.of(context)?.isCurrent ?? true);
  }

  @override
  void dispose() {
    _count(false);
    super.dispose();
  }

  void _count(bool current) {
    if (current == _counted) return;
    _counted = current;
    // After the frame: the bar, which listens, is built in it already.
    final change = current ? 1 : -1;
    WidgetsBinding.instance
      ..addPostFrameCallback((_) => WindowsChrome.seeThrough.value += change)
      ..ensureVisualUpdate();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

/// The bar's parts, with the search field where [WindowsChrome.searchWidth]
/// and [WindowsChrome.searchLeft] put it. A field too narrow for its hint
/// is a button that opens into the field while the chat list is searched:
/// from the start of the bar to its own end, in [SearchOpenMotion], the
/// title beside it fading and drifting, and its search icon turning into
/// its close button (see [TitleBarSearchField]). The account button stays.
/// Before sign in the bar holds only the window buttons, on a clear band;
/// over a sign-in step too, whatever the account (see
/// [WindowsTitleBarSeeThrough]).
class _TitleBar extends StatefulWidget {
  final TitleBarSearch search;

  const _TitleBar({required this.search});

  @override
  State<_TitleBar> createState() => _TitleBarState();
}

class _TitleBarState extends State<_TitleBar>
    with SingleTickerProviderStateMixin {
  TitleBarSearch get _search => widget.search;

  /// The client whose account the bar shows, and its sign-in changes: the
  /// app does not rebuild the bar when the account signs out, which leaves
  /// it on a page with no chat list to tell it.
  Client? _watched;
  StreamSubscription<LoginState>? _loginChanges;

  void _watch(Client? client) {
    if (client == _watched) return;
    _loginChanges?.cancel();
    _watched = client;
    _loginChanges = client?.onLoginStateChanged.stream.listen((_) {
      if (mounted) setState(() {});
    });
  }

  late final AnimationController _open;
  late final CurvedAnimation _grow;
  late final Listenable _searchState;
  late bool _wasSearching;

  /// Whether the chat list is searched from the bar: the field has the
  /// cursor or text, or the list is in its search.
  bool get _searching {
    final list = _search.list.value;
    return _search.focusNode.hasFocus ||
        _search.textController.text.isNotEmpty ||
        (list != null && list.mounted && list.isSearchMode);
  }

  @override
  void initState() {
    super.initState();
    _wasSearching = _searching;
    _open = SearchOpenMotion.controller(this, open: _wasSearching);
    _grow = SearchOpenMotion.grow(_open);
    _searchState = Listenable.merge([
      _search.focusNode,
      _search.textController,
      _search.list,
      _search.listState,
    ])..addListener(_onSearchChanged);
  }

  void _onSearchChanged() {
    final searching = _searching;
    if (searching == _wasSearching || !mounted) return;
    _wasSearching = searching;
    final list = _search.list.value;
    SearchOpenMotion.run(
      _open,
      context,
      open: searching,
      instantly: list != null && list.mounted && list.closesSearchInstantly,
    );
  }

  @override
  void dispose() {
    _searchState.removeListener(_onSearchChanged);
    _loginChanges?.cancel();
    _grow.dispose();
    _open.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final textDirection = Directionality.of(context);
    final width = MediaQuery.sizeOf(context).width;
    final client = Result(() => Matrix.of(context).client).asValue?.value;
    _watch(client);
    return ListenableBuilder(
      listenable: Listenable.merge([
        _search.list,
        WindowsChrome.seeThrough,
        LinuxTitleBar.settings,
      ]),
      builder: (context, _) {
        final list = _search.list.value;
        // Over a sign-in step the page runs up under a clear band and the
        // bar holds only the window buttons.
        final seeThrough = WindowsChrome.seeThrough.value > 0;
        // Nothing to search or switch before sign in.
        final signedIn =
            !seeThrough && (list != null || (client?.isLogged() ?? false));
        // In column mode the chat list's rail runs up through the band, so
        // the bar, and the part of it that moves the window, start after it
        // (unless window buttons sit over the rail's column, below).
        final barLeft = list != null && FluffyThemes.isColumnModeByWidth(width)
            ? FluffyThemes.navRailWidth
            : 0.0;
        // Window buttons at the bar's start sit in the window's top left
        // corner, and the title comes after them. With the rail showing they
        // are centred over its column, its tiles starting below the bar (see
        // ChatListView); buttons wider than the rail widen that corner cell
        // alone, keeping the same inset on both sides of them.
        final startButtons = WindowsChrome.startButtonsWidth;
        final startCell = startButtons > 0 && barLeft > 0
            ? math.max(barLeft, startButtons + LinuxWindowControls.edgeInset)
            : barLeft + startButtons;
        final startInset = startCell - barLeft;
        final left = barLeft + startInset;
        final searchWidth = WindowsChrome.searchWidth(
          width,
          barLeft: barLeft,
          startInset: startInset,
        );
        final searchLeft = WindowsChrome.searchLeft(
          width,
          barLeft: barLeft,
          startInset: startInset,
        );
        final opens = searchWidth < TitleBarSearchField.hintWidth;
        // Transparent, so the band left of the bar takes no pointer and the
        // rail's tiles there stay clickable.
        return Material(
          type: MaterialType.transparency,
          child: SizedBox(
            height: WindowsChrome.height,
            width: width,
            child: AnimatedBuilder(
              animation: _open,
              builder: (context, _) {
                final open = opens ? _open.value : 0.0;
                final fieldLeft = opens
                    ? ui.lerpDouble(searchLeft, left + 16, _grow.value)!
                    : searchLeft;
                return Stack(
                  children: [
                    // Clear while the bar holds nothing but the window
                    // buttons, so the page shows under it.
                    Positioned(
                      left: startButtons > 0 ? 0 : barLeft,
                      top: 0,
                      right: 0,
                      bottom: 0,
                      child: ColoredBox(
                        color: signedIn
                            ? theme.colorScheme.surface
                            : Colors.transparent,
                        child: const WindowMoveArea(child: SizedBox.expand()),
                      ),
                    ),
                    // The chat filter as the list column's title, its text
                    // level with the list's avatars 16 in from the column's
                    // edge.
                    if (list != null && !seeThrough)
                      Positioned(
                        key: const ValueKey('title'),
                        left: left + 16,
                        top: 0,
                        bottom: 0,
                        child: IgnorePointer(
                          ignoring: open > 0,
                          child: SearchOpenMotion.title(
                            open,
                            textDirection,
                            Center(
                              child: ValueListenableBuilder(
                                valueListenable: _search.listState,
                                builder: (context, _, _) => ChatFilterButton(
                                  controller: list,
                                  unfilteredText: L10n.of(context).chats,
                                  // Stops 16 short of the search field.
                                  maxWidth: math.max(
                                    0,
                                    searchLeft - 16 - (left + 16),
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    if (signedIn)
                      Positioned(
                        key: const ValueKey('search'),
                        top:
                            (WindowsChrome.height -
                                TitleBarSearchField.height) /
                            2,
                        left: fieldLeft,
                        width: searchLeft + searchWidth - fieldLeft,
                        height: TitleBarSearchField.height,
                        child: TitleBarSearchField(
                          search: _search,
                          restWidth: searchWidth,
                          openWidth: searchLeft + searchWidth - (left + 16),
                          open: open,
                          grown: opens ? _grow.value : 0,
                        ),
                      ),
                    if (signedIn)
                      Positioned(
                        key: const ValueKey('account'),
                        top:
                            (WindowsChrome.height - WindowsChrome.avatarSize) /
                            2,
                        right: WindowsChrome.avatarInset,
                        width: WindowsChrome.avatarSize,
                        height: WindowsChrome.avatarSize,
                        child: TitleBarAccountButton(
                          search: _search,
                          size: WindowsChrome.avatarSize,
                        ),
                      ),
                    if (WindowsChrome.startButtonsWidth > 0)
                      Positioned(
                        key: const ValueKey('start window buttons'),
                        top: 0,
                        bottom: 0,
                        left: barLeft > 0
                            ? (startCell -
                                      startButtons -
                                      LinuxWindowControls.edgeInset) /
                                  2
                            : 0,
                        child: WindowButtons(onDark: seeThrough, atStart: true),
                      ),
                    Positioned(
                      key: const ValueKey('window buttons'),
                      top: 0,
                      bottom: 0,
                      right: 0,
                      child: WindowButtons(onDark: seeThrough),
                    ),
                  ],
                );
              },
            ),
          ),
        );
      },
    );
  }
}

/// The window's minimise, maximise (or restore) and close buttons, as the
/// title bar draws them at its right end, or, with [atStart], those it
/// draws at its left end: none on Windows. On Linux, those of the
/// desktop's layout for that end ([LinuxWindowControls]). A page that
/// covers the title bar, such as the media viewer, shows them itself.
class WindowButtons extends StatefulWidget {
  /// Whether they sit on a dark page rather than on the app's surface, as
  /// over a sign-in step: light glyphs and fills in either theme.
  final bool onDark;

  /// Whether these are the buttons of the bar's left end.
  final bool atStart;

  const WindowButtons({this.onDark = false, this.atStart = false, super.key});

  @override
  State<WindowButtons> createState() => _WindowButtonsState();
}

class _WindowButtonsState extends State<WindowButtons> with WindowListener {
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
    if (LinuxTitleBar.drawn) {
      return ValueListenableBuilder(
        valueListenable: LinuxTitleBar.settings,
        builder: (context, settings, _) {
          final controls = widget.atStart
              ? settings.layout.start
              : settings.layout.end;
          if (controls.isEmpty) return const SizedBox.shrink();
          return Padding(
            padding: widget.atStart
                ? const EdgeInsets.only(left: LinuxWindowControls.edgeInset)
                : const EdgeInsets.only(right: LinuxWindowControls.edgeInset),
            child: LinuxWindowControls(
              controls: controls,
              onDark: widget.onDark,
            ),
          );
        },
      );
    }
    if (widget.atStart) return const SizedBox.shrink();
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        _CaptionButton(
          glyph: _CaptionGlyph.minimize,
          onPressed: windowManager.minimize,
          onDark: widget.onDark,
        ),
        _maximized
            ? _CaptionButton(
                glyph: _CaptionGlyph.restore,
                onPressed: windowManager.unmaximize,
                onDark: widget.onDark,
              )
            : _CaptionButton(
                glyph: _CaptionGlyph.maximize,
                onPressed: windowManager.maximize,
                onDark: widget.onDark,
              ),
        _CaptionButton(
          glyph: _CaptionGlyph.close,
          onPressed: windowManager.close,
          onDark: widget.onDark,
        ),
      ],
    );
  }
}

/// Moves the window when dragged and maximises or restores it on a double
/// click, for the empty parts of a bar that stands in for the title bar. On
/// Linux a double, middle or right click does what the desktop's title bar
/// settings say ([LinuxTitleBarArea]): by default a right click opens the
/// window menu.
class WindowMoveArea extends StatelessWidget {
  final Widget child;

  const WindowMoveArea({required this.child, super.key});

  @override
  Widget build(BuildContext context) => LinuxTitleBar.drawn
      ? LinuxTitleBarArea(child: child)
      : DragToMoveArea(child: child);
}

/// The window's full screen mode, where it covers the taskbar.
abstract final class WindowFullScreen {
  static Future<bool> get isOn async {
    try {
      return await windowManager.isFullScreen();
    } catch (e, s) {
      Logs().w('Unable to read whether the window is full screen', e, s);
      return false;
    }
  }

  static Future<void> set(bool on) async {
    try {
      await windowManager.setFullScreen(on);
    } catch (e, s) {
      Logs().w('Unable to set full screen', e, s);
    }
  }
}

enum _CaptionGlyph { minimize, maximize, restore, close }

/// A window button as Windows 11 draws one: the bar's height, 46 wide, a
/// thin 10 by 10 glyph, a faint fill on hover and the system red behind the
/// close button.
class _CaptionButton extends StatefulWidget {
  final _CaptionGlyph glyph;
  final VoidCallback onPressed;

  /// See [WindowButtons.onDark].
  final bool onDark;

  const _CaptionButton({
    required this.glyph,
    required this.onPressed,
    this.onDark = false,
  });

  static const closeRed = Color(0xFFC42B1C);

  @override
  State<_CaptionButton> createState() => _CaptionButtonState();
}

class _CaptionButtonState extends State<_CaptionButton> {
  bool _hovered = false;
  bool _pressed = false;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final dark = widget.onDark || theme.brightness == Brightness.dark;
    final close = widget.glyph == _CaptionGlyph.close;
    final Color background;
    // On a dark page in the light theme the glyphs turn white, as they are
    // in a dark window.
    var glyphColor = theme.brightness == Brightness.light && widget.onDark
        ? Colors.white
        : theme.colorScheme.onSurface;
    if (close && (_hovered || _pressed)) {
      background = _pressed
          ? _CaptionButton.closeRed.withValues(alpha: 0.9)
          : _CaptionButton.closeRed;
      glyphColor = Colors.white;
    } else if (_pressed) {
      // The subtle fills of the Windows 11 design tokens.
      background = dark ? const Color(0x0AFFFFFF) : const Color(0x06000000);
    } else if (_hovered) {
      background = dark ? const Color(0x0FFFFFFF) : const Color(0x09000000);
    } else {
      background = Colors.transparent;
    }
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
        child: Container(
          width: WindowsChrome.captionButtonWidth,
          height: WindowsChrome.height,
          color: background,
          alignment: Alignment.center,
          child: CustomPaint(
            size: const ui.Size.square(10),
            painter: _CaptionGlyphPainter(widget.glyph, glyphColor),
          ),
        ),
      ),
    );
  }
}

class _CaptionGlyphPainter extends CustomPainter {
  final _CaptionGlyph glyph;
  final Color color;

  const _CaptionGlyphPainter(this.glyph, this.color);

  @override
  void paint(Canvas canvas, ui.Size size) {
    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1
      ..isAntiAlias = true;
    switch (glyph) {
      case _CaptionGlyph.minimize:
        canvas.drawLine(const Offset(0, 5.5), const Offset(10, 5.5), paint);
      case _CaptionGlyph.maximize:
        canvas.drawRRect(
          RRect.fromLTRBR(0.5, 0.5, 9.5, 9.5, const Radius.circular(1)),
          paint,
        );
      case _CaptionGlyph.restore:
        // The window in front, and the edges of the one behind it.
        canvas.drawRRect(
          RRect.fromLTRBR(0.5, 2.5, 7.5, 9.5, const Radius.circular(1)),
          paint,
        );
        canvas.drawPath(
          Path()
            ..moveTo(2.5, 0.5)
            ..lineTo(8.5, 0.5)
            ..arcToPoint(
              const Offset(9.5, 1.5),
              radius: const Radius.circular(1),
            )
            ..lineTo(9.5, 7.5),
          paint,
        );
      case _CaptionGlyph.close:
        canvas.drawLine(const Offset(0.5, 0.5), const Offset(9.5, 9.5), paint);
        canvas.drawLine(const Offset(9.5, 0.5), const Offset(0.5, 9.5), paint);
    }
  }

  @override
  bool shouldRepaint(_CaptionGlyphPainter oldDelegate) =>
      glyph != oldDelegate.glyph || color != oldDelegate.color;
}
