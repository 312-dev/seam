// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:fluffychat/config/setting_keys.dart';
import 'package:fluffychat/utils/app_zoom/zoom_binding.dart';
import 'package:flutter/foundation.dart';

/// The app-wide zoom of the desktop apps, as a browser's page zoom works:
/// Ctrl (Cmd on macOS) with plus, minus and 0 (see [AppZoomShortcuts]).
///
/// On Android and iOS the zoom is always 1: [enabled] is false there and
/// every change is ignored.
class AppZoomController extends ChangeNotifier {
  /// The levels plus and minus step through, as factors.
  static const steps = <double>[
    0.67,
    0.75,
    0.80,
    0.90,
    1.00,
    1.10,
    1.25,
    1.50,
    1.75,
    2.00,
  ];

  static double get minZoom => steps.first;
  static double get maxZoom => steps.last;

  /// Zoom steps are compared with this tolerance, as a restored level may
  /// carry floating point noise.
  static const _epsilon = 1e-6;

  /// Whether the platform zooms at all.
  final bool enabled;

  /// Applies a level to the windows.
  final void Function(double level)? _apply;

  /// Stores a level for the next start.
  final Future<void> Function(double level)? _persist;

  double _level;

  /// How many views, such as the photo viewer, handle plus, minus and 0
  /// themselves right now.
  int _suppressors = 0;

  /// Counts the changes the user made, including ones that leave the level
  /// where it was because it is at an end of [steps]. [AppZoomScope] flashes
  /// the level on each.
  int changes = 0;

  AppZoomController({
    required this.enabled,
    double initial = 1.0,
    void Function(double level)? apply,
    Future<void> Function(double level)? persist,
  }) : _apply = apply,
       _persist = persist,
       _level = enabled ? clampLevel(initial) : 1.0 {
    if (_level != 1.0) _apply?.call(_level);
  }

  /// The controller the app uses. Replaced by [installForApp] before the
  /// first frame; until then, and in tests, it does nothing.
  static AppZoomController instance = AppZoomController(enabled: false);

  /// Creates [instance] for the running app: it zooms the windows through
  /// the [binding] (null where the platform does not zoom, when it does
  /// nothing) and keeps the level in [AppSettings.appZoom]. Needs
  /// [AppSettings.init] to have run.
  static AppZoomController installForApp(ZoomWidgetsFlutterBinding? binding) =>
      instance = AppZoomController(
        enabled: binding != null,
        initial: AppSettings.appZoom.value,
        apply: binding == null ? null : (level) => binding.zoom = level,
        persist: AppSettings.appZoom.setItem,
      );

  static double clampLevel(double level) =>
      level.isFinite ? level.clamp(minZoom, maxZoom) : 1.0;

  /// The zoom now, as a factor: 1.25 is 125%.
  double get level => _level;

  /// [level] as the percentage shown to the user.
  int get percent => (_level * 100).round();

  /// Whether a view handles the zoom keys itself, so the app's shortcuts
  /// stand aside.
  bool get suppressed => _suppressors > 0;

  /// A view calls this while it handles the zoom keys itself and
  /// [releaseSuppression] when it stops.
  void suppress() => _suppressors++;

  void releaseSuppression() {
    assert(_suppressors > 0, 'releaseSuppression without suppress');
    if (_suppressors > 0) _suppressors--;
  }

  /// The next step above [level].
  void zoomIn() {
    if (!enabled || suppressed) return;
    _change(
      steps.firstWhere((s) => s > _level + _epsilon, orElse: () => maxZoom),
    );
  }

  /// The next step below [level].
  void zoomOut() {
    if (!enabled || suppressed) return;
    _change(
      steps.lastWhere((s) => s < _level - _epsilon, orElse: () => minZoom),
    );
  }

  /// Back to 100%.
  void reset() {
    if (!enabled || suppressed) return;
    _change(1.0);
  }

  void _change(double level) {
    changes++;
    if ((level - _level).abs() > _epsilon) {
      _level = level;
      _apply?.call(level);
      _persist?.call(level);
    }
    notifyListeners();
  }
}
