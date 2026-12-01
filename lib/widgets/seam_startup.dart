// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';

import 'package:fluffychat/widgets/seam_stitch_loader.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

/// The screen the app opens on while it loads: the stitch loader, white on
/// Seam Cobalt, where the Android launch screen has the mark.
///
/// The Android 12+ system splash screen draws its icon,
/// `seam_splash_icon.xml`, at 288 dp with the icon artboard in its middle
/// 192 dp, so the loader's artboard is [loaderSize] dp, centred in the
/// window. That icon plays the opening of the loader's loop and then rests
/// (see [SeamStitchMotion.splashEnd]); when the splash screen is ready to
/// go, MainActivity asks this screen to take over (`SplashHandoff.kt`), and
/// the loader draws the moment the icon is at before the splash screen is
/// removed, so the stitch being sewn carries on rather than starting over.
/// Before Android 12 the launch screen shows the mark still
/// (`seam_splash_mark.xml`, the same size and place) and the loader begins
/// on that logo pose. When the app is ready the loader settles on the logo
/// at once ([SeamStitchLoader.landEarly]), so a start never waits on the
/// animation, and the whole screen fades into the app, unless a page has
/// asked to take over from it ([handOff]).
class SeamStartup extends StatefulWidget {
  final Future<Widget> app;

  const SeamStartup({required this.app, super.key});

  static const Color cobalt = Color(0xFF1A5AD7);
  static const double loaderSize = 192;

  /// How long the app may take to load before the loader is put up. A start
  /// that is ready sooner goes straight from the system splash screen (or,
  /// on desktop, the empty window) to the app.
  static const Duration grace = Duration(milliseconds: 300);

  /// Runs [app] once it has loaded, with the loader in front of it if that
  /// takes longer than [grace].
  static Future<void> run(Future<Widget> app) async {
    if (!kIsWeb && defaultTargetPlatform == TargetPlatform.android) {
      splashChannel.setMethodCallHandler(onSplash);
    }
    final ready = await app
        .then<Widget?>((widget) => widget)
        .timeout(grace, onTimeout: () => null);
    runApp(ready ?? SeamStartup(app: app));
  }

  static bool _showing = false;
  static VoidCallback? _takeOver;

  /// MainActivity's hand-off from the Android 12+ system splash screen
  /// (`SplashHandoff.kt`).
  @visibleForTesting
  static const MethodChannel splashChannel = MethodChannel(
    'chat.fluffy.fluffychat/splash',
  );
  static final GlobalKey<SeamStitchLoaderState> _loader = GlobalKey();
  static Timer? _splashGone;

  /// The splash screen is ready to go: `takeOver`, with the moment its icon
  /// began to animate in milliseconds since the epoch (null when it has no
  /// animated icon). Answers `drawn` once the loader shows the pose the
  /// icon is at, for the splash screen to be removed at once, or `fade`
  /// for it to fade out instead: the app is already showing or the loader
  /// is already settling on the logo, the splash screen had no icon, or the
  /// loader is held still by reduced motion.
  /// `released` says the splash screen has gone, and the loader runs on.
  @visibleForTesting
  static Future<Object?> onSplash(MethodCall call) async {
    switch (call.method) {
      case 'takeOver':
        final start = call.arguments as int?;
        final loader = _loader.currentState;
        if (!_showing || start == null || loader == null || !loader.canFollow) {
          return 'fade';
        }
        // Past its end the icon rests on its last pose, and so does the
        // loader until the splash screen has gone.
        loader.follow(
          () => clampDouble(
            (DateTime.now().millisecondsSinceEpoch - start) / 1000,
            0,
            SeamStitchMotion.splashEnd,
          ),
        );
        // The pose is painted, and on the screen, before the splash screen
        // goes.
        await WidgetsBinding.instance.endOfFrame;
        await WidgetsBinding.instance.endOfFrame;
        // Should `released` never come, the loader runs on all the same.
        _splashGone?.cancel();
        _splashGone = Timer(const Duration(milliseconds: 500), _releaseLoader);
        return 'drawn';
      case 'released':
        _releaseLoader();
        return null;
    }
    throw MissingPluginException();
  }

  static void _releaseLoader() {
    _splashGone?.cancel();
    _splashGone = null;
    _loader.currentState?.release();
  }

  /// For a page whose first frame matches the start screen's last one (the
  /// welcome page, which begins as a full screen of cobalt with the mark at
  /// the same size and place): calls [takeOver] once the start screen is
  /// out of the way, at once if it was never shown or has gone. While a
  /// page waits here, the start screen ends by vanishing instead of
  /// fading, so the page can carry the motion on.
  static void handOff(VoidCallback takeOver) {
    if (!_showing) {
      takeOver();
      return;
    }
    _takeOver = takeOver;
  }

  static void _release() {
    _showing = false;
    final takeOver = _takeOver;
    _takeOver = null;
    takeOver?.call();
  }

  @override
  State<SeamStartup> createState() => _SeamStartupState();
}

class _SeamStartupState extends State<SeamStartup> {
  Widget? _app;
  bool _landed = false;
  bool _gone = false;

  @override
  void initState() {
    super.initState();
    SeamStartup._showing = true;
    widget.app.then(
      (app) {
        if (mounted) setState(() => _app = app);
      },
      onError: (Object e, StackTrace s) =>
          Zone.current.handleUncaughtError(e, s),
    );
  }

  @override
  Widget build(BuildContext context) {
    final app = _app;
    return Directionality(
      textDirection: TextDirection.ltr,
      child: Stack(
        fit: StackFit.expand,
        children: [
          if (app != null) KeyedSubtree(key: const ValueKey('app'), child: app),
          if (!_gone)
            AnimatedOpacity(
              key: const ValueKey('loader'),
              opacity: _landed ? 0 : 1,
              duration: const Duration(milliseconds: 500),
              curve: Curves.ease,
              onEnd: () {
                setState(() => _gone = true);
                SeamStartup._release();
              },
              child: AnnotatedRegion<SystemUiOverlayStyle>(
                value: const SystemUiOverlayStyle(
                  statusBarColor: Colors.transparent,
                  systemNavigationBarColor: Colors.transparent,
                  statusBarIconBrightness: Brightness.light,
                  statusBarBrightness: Brightness.dark,
                  systemNavigationBarIconBrightness: Brightness.light,
                ),
                child: MediaQuery.fromView(
                  view: View.of(context),
                  child: ColoredBox(
                    color: SeamStartup.cobalt,
                    child: Center(
                      child: SeamStitchLoader(
                        key: SeamStartup._loader,
                        size: SeamStartup.loaderSize,
                        landEarly: true,
                        pale: SeamStitchPainter.periwinkle,
                        loading: app == null,
                        onLanded: () {
                          if (SeamStartup._takeOver != null) {
                            setState(() => _gone = true);
                            SeamStartup._release();
                            return;
                          }
                          setState(() => _landed = true);
                        },
                      ),
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}
