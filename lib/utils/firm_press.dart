// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';

import 'package:fluffychat/utils/haptics.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';

/// Android's deep press, as `FirmPressBridge.kt` reports it.
///
/// A Pixel has no force sensor. From Android 10 (API 29) the system
/// classifies a touch that is pressed in firmly as
/// `MotionEvent.CLASSIFICATION_DEEP_PRESS`, which Flutter's pointer events
/// do not carry. The Kotlin side watches the touches of the activity (it
/// never consumes one) and sends a `deepPress` call over the
/// [channelName] channel, once per touch, with the `x` and `y` of the finger
/// in logical pixels and `t`, the event's time in milliseconds on the
/// clock of `PointerEvent.timeStamp`. `isDeepPressSupported` answers whether
/// the platform can classify at all (API 29 or later).
///
/// On a phone like the Pixel 10 Pro the classifier fires only when nearly the
/// whole thumb lies flat on the glass, so the deep press is a second trigger
/// beside [pressureThreshold]: [FirmPressGate] also reads the touch's own
/// pressure from Flutter's pointer events.
///
/// The call carries no widget. [FirmPressGate]s register the fingers that
/// are down on them, and a deep press goes to the gate whose finger is
/// nearest. Where the screen reports no usable pressure either (see
/// [pressureReliable]; an older Android, iOS, desktop, web) a gate falls back
/// to a longer hold, see
/// [FirmPressGate.extendedHold].
class FirmPress {
  /// The service the app uses. Tests may put another here.
  static FirmPress instance = FirmPress();

  static const channelName = 'chat.fluffy.fluffychat/firm_press';

  /// The pressure, as a fraction of the device's range (see
  /// [FirmPressGate.normalizedPressure]), at which a touch counts as a firm
  /// press: 175 of 255, which is 0.686.
  ///
  /// Measured with `getevent` on a Pixel 10 Pro (`synaptics_tcm_touch`,
  /// `ABS_MT_PRESSURE` 0 to 255), three touches each:
  ///
  /// | Touch | at 150 ms | at 300 ms | peak |
  /// |---|---|---|---|
  /// | normal long press | 131, 108, 118 | 157, 129, 132 | 178, 152, 154, only at 0.65 to 0.70 s |
  /// | firm press | 159, 170, 168 | 192, 190, 185 | 218, 210, 200 |
  ///
  /// 175 lies above every normal touch within its first 400 ms (the highest
  /// is 157) and below every firm one by 300 ms (the lowest is 185), and a
  /// normal press only reaches it after the 400 ms window, see
  /// [FirmPressGate.pressureWindow].
  static const double pressureThreshold = 175 / 255;

  /// How far, in logical pixels, a deep press may be from the finger that
  /// caused it and still be matched to it. The two positions are the same
  /// point in two coordinate spaces, the window's and the Flutter view's, and
  /// the finger moves between the samples, so this is generous; only the
  /// nearest finger is chosen from those within it.
  static const double maxDistance = 120;

  final MethodChannel _channel;
  final bool Function() _eligible;
  final Set<FirmPressGate> _gates = {};
  Future<void>? _initialized;
  bool _supported = false;

  FirmPress({MethodChannel? channel, bool Function()? eligible})
    : _channel = channel ?? const MethodChannel(channelName),
      _eligible = eligible ?? _onAndroid;

  static bool _onAndroid() =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  /// Whether this device's touch screen has been seen to report pressures
  /// that vary. A screen that reports none, or one fixed value, never does,
  /// and then pressure says nothing about how firm a touch is.
  bool get pressureReliable => _pressureVaries;
  bool _pressureVaries = false;

  /// Whether this device reports a deep press. False until
  /// [ensureInitialized] has completed.
  bool get supported => _supported;

  /// Starts listening and asks the platform whether it can classify a deep
  /// press. Safe to call again; the platform is asked once.
  Future<void> ensureInitialized() => _initialized ??= _initialize();

  Future<void> _initialize() async {
    if (!_eligible()) return;
    _channel.setMethodCallHandler(_onCall);
    try {
      _supported =
          await _channel.invokeMethod<bool>('isDeepPressSupported') ?? false;
    } on PlatformException {
      _supported = false;
    } on MissingPluginException {
      _supported = false;
    }
  }

  Future<void> _onCall(MethodCall call) async {
    if (call.method != 'deepPress') return;
    final args = call.arguments;
    if (args is! Map) return;
    final x = args['x'];
    final y = args['y'];
    if (x is! num || y is! num) return;
    final t = args['t'];
    _deepPress(
      Offset(x.toDouble(), y.toDouble()),
      t is num ? Duration(milliseconds: t.toInt()) : null,
    );
  }

  void _deepPress(Offset position, Duration? time) {
    FirmPressGate? nearest;
    var nearestDistance = maxDistance;
    for (final gate in _gates) {
      final distance = gate._distanceTo(position);
      if (distance == null || distance > nearestDistance) continue;
      nearest = gate;
      nearestDistance = distance;
    }
    nearest?._deepPress(time);
  }
}

/// What a gate does when its press turns out to be a peek: the [pointer]
/// still down, its [position], and whether a long press had already
/// claimed it ([afterLongPress], the fallback of a longer hold, which the
/// caller undoes the long press's selection for).
typedef FirmPressPeek =
    void Function(int pointer, Offset position, {required bool afterLongPress});

/// Decides, for one widget a finger touches, whether the touch is a firm
/// press (a peek) or a long press (selecting, dragging), so that exactly one
/// of them happens.
///
/// The widget feeds it the raw pointer events of its `Listener` and asks
/// [claimLongPress] when its own long press recognizer fires. Whichever of a
/// deep press and a long press comes first wins the touch:
///
/// - A deep press first calls [onPeek], plays the heavy haptic and sets
///   [firmFired]; [claimLongPress] then answers false. The widget has to
///   take its long press and tap away for the rest of the touch (a rebuild
///   that leaves out those handlers removes their recognizers, and a lift
///   must not open the chat).
/// - A long press first makes a later deep press of the same touch do
///   nothing.
///
/// A touch is also a firm press when its pressure reaches
/// [FirmPress.pressureThreshold] within [pressureWindow] of going down
/// without the finger moving past the touch slop. That window ends before a
/// long press fires, so it wins the touch as a deep press does, and a normal
/// touch whose pressure builds up later does not count. It applies only
/// where the screen reports a real pressure range that varies
/// ([FirmPress.pressureReliable]).
///
/// Where it does not, a long press that is then held still for
/// [extendedHold] more calls [onPeek] with `afterLongPress`, so a peek stays
/// reachable. A mouse never peeks this way; its right-click menu is the way
/// there.
class FirmPressGate {
  /// How long after a long press the finger must stay put to peek, where
  /// the screen reports no usable pressure.
  static const extendedHold = Duration(milliseconds: 600);

  /// How long after the finger goes down its pressure may reach
  /// [FirmPress.pressureThreshold] and count as firm.
  static const pressureWindow = Duration(milliseconds: 400);

  final FirmPress _service;
  final bool Function() _enabled;
  final FirmPressPeek onPeek;

  FirmPressGate({
    required this.onPeek,
    bool Function()? enabled,
    FirmPress? service,
  }) : _service = service ?? FirmPress.instance,
       _enabled = enabled ?? (() => true);

  int? _pointer;
  Offset _downPosition = Offset.zero;
  Offset _position = Offset.zero;
  Duration _downTime = Duration.zero;
  bool _longPress = false;
  bool _firm = false;
  Timer? _holdTimer;

  /// The touch's last pressure, to see whether it varies, and whether it
  /// has moved past the touch slop (after which pressure no longer counts).
  double? _lastPressure;
  bool _moved = false;

  /// Whether the current or last touch was taken as a firm press. It stays
  /// set after the finger lifts, until the next one goes down.
  bool get firmFired => _firm;

  /// Whether the finger of the current touch is still down.
  bool get touching => _pointer != null;

  void pointerDown(PointerDownEvent event) {
    _end();
    _firm = false;
    _longPress = false;
    _lastPressure = null;
    _moved = false;
    if (event.kind == PointerDeviceKind.mouse ||
        event.kind == PointerDeviceKind.trackpad) {
      return;
    }
    _pointer = event.pointer;
    _downPosition = _position = event.position;
    _downTime = event.timeStamp;
    if (_service.supported && _enabled()) _service._gates.add(this);
    _checkPressure(event);
  }

  void pointerMove(PointerMoveEvent event) {
    if (event.pointer != _pointer) return;
    _position = event.position;
    if ((_position - _downPosition).distance > kTouchSlop) {
      _holdTimer?.cancel();
      _holdTimer = null;
      _moved = true;
    }
    _checkPressure(event);
  }

  /// [event]'s pressure as a fraction of the screen's range, or null where
  /// the screen reports no range.
  static double? normalizedPressure(PointerEvent event) {
    final range = event.pressureMax - event.pressureMin;
    if (!(range > 0)) return null;
    return (event.pressure - event.pressureMin) / range;
  }

  void _checkPressure(PointerEvent event) {
    if (event.kind != PointerDeviceKind.touch) return;
    final pressure = normalizedPressure(event);
    if (pressure == null) return;
    final last = _lastPressure;
    if (last != null && (pressure - last).abs() > 1e-6) {
      _service._pressureVaries = true;
    }
    _lastPressure = pressure;
    if (_moved ||
        !_service._pressureVaries ||
        pressure < FirmPress.pressureThreshold ||
        event.timeStamp - _downTime > pressureWindow) {
      return;
    }
    _fire();
  }

  void pointerUp(PointerUpEvent event) {
    if (event.pointer == _pointer) _end();
  }

  void pointerCancel(PointerCancelEvent event) {
    if (event.pointer == _pointer) _end();
  }

  /// Called when the widget's long press fires. Answers whether it may
  /// go on: false when a firm press took the touch first.
  bool claimLongPress() {
    if (_firm) return false;
    _longPress = true;
    if (_pointer != null && !_service.pressureReliable && _enabled()) {
      _holdTimer?.cancel();
      _holdTimer = Timer(extendedHold, _extendedHold);
    }
    return true;
  }

  void dispose() => _end();

  void _end() {
    _pointer = null;
    _holdTimer?.cancel();
    _holdTimer = null;
    _service._gates.remove(this);
  }

  double? _distanceTo(Offset position) =>
      _pointer == null ? null : (_position - position).distance;

  void _deepPress(Duration? time) {
    final pointer = _pointer;
    if (pointer == null || _longPress || _firm || !_enabled()) return;
    // A deep press from before this finger went down belongs to an earlier
    // touch.
    if (time != null &&
        time > Duration.zero &&
        time + const Duration(milliseconds: 50) < _downTime) {
      return;
    }
    _fire();
  }

  /// Takes the touch as a firm press, unless something has taken it.
  void _fire() {
    final pointer = _pointer;
    if (pointer == null || _longPress || _firm || !_enabled()) return;
    _firm = true;
    _service._gates.remove(this);
    _holdTimer?.cancel();
    _holdTimer = null;
    Haptics.instance.chatPeeked();
    onPeek(pointer, _position, afterLongPress: false);
  }

  void _extendedHold() {
    _holdTimer = null;
    final pointer = _pointer;
    // Not checked against [_enabled] again: the long press that came first
    // may itself have turned it off, by starting a selection.
    if (pointer == null || _firm) return;
    _firm = true;
    Haptics.instance.chatPeeked();
    onPeek(pointer, _position, afterLongPress: true);
  }
}
