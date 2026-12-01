// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';
import 'dart:math' as math;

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
  /// [FirmPressGate.normalizedPressure]), at which a touch becomes armed as
  /// a firm press: 185 of 255, which is 0.725.
  ///
  /// Measured with `getevent` on a Pixel 10 Pro (`synaptics_tcm_touch`,
  /// `ABS_MT_PRESSURE` 0 to 255), three touches each:
  ///
  /// | Touch | at 150 ms | at 300 ms | peak |
  /// |---|---|---|---|
  /// | normal long press | 131, 108, 118 | 157, 129, 132 | 178, 152, 154, only at 0.65 to 0.70 s |
  /// | firm press | 159, 170, 168 | 192, 190, 185 | 218, 210, 200 |
  ///
  /// 185 is the lowest firm press at 300 ms, so every firm press measured
  /// arms by then, and it lies 28 above the hardest normal touch within its
  /// first 400 ms (157), where 175 lay 18 above: a touch that is only
  /// firm-ish (up to 184 in that time) no longer arms. A normal press
  /// reaches 178 at most, and only after the 400 ms window, see
  /// [FirmPressGate.pressureWindow].
  static const double pressureThreshold = 185 / 255;

  /// The pressure below which an armed touch is no longer held firmly, and
  /// its progress towards the peek drains (see [FirmPressGate.rateFor]):
  /// 160 of 255, which is 0.627.
  ///
  /// It lies 25 under [pressureThreshold], so that a touch that has just
  /// crossed that is not let go by the sensor's jitter. It lies just above
  /// the hardest normal touch at 300 ms (157), so that easing a firm press
  /// off to a normal one's pressure does let it go. The figures are the
  /// table's on [pressureThreshold].
  static const double releaseThreshold = 160 / 255;

  /// The hardest press measured, 218 of 255 (the table's on
  /// [pressureThreshold]), at and above which a press opens its peek
  /// fastest, see [FirmPressGate.fastestOpen].
  static const double hardestPressure = 218 / 255;

  /// How far, in logical pixels, a deep press may be from the finger that
  /// caused it and still be matched to it. The two positions are the same
  /// point in two coordinate spaces, the window's and the Flutter view's, and
  /// the finger moves between the samples, so this is generous; only the
  /// nearest finger is chosen from those within it.
  static const double maxDistance = 120;

  final MethodChannel _channel;
  final bool Function() _eligible;
  final Set<FirmPressGate> _gates = {};

  /// The gates a finger is down on.
  final Set<FirmPressGate> _touched = {};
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
/// [claimLongPress] when its own long press recognizer fires.
///
/// Two things make a touch [armed], as long as the long press has not claimed
/// it and the finger has not moved past the touch slop: its pressure reaching
/// [FirmPress.pressureThreshold] within [pressureWindow] of going down, which
/// counts only where the screen reports a real pressure range that varies
/// ([FirmPress.pressureReliable]), and a deep press. A normal touch whose
/// pressure builds up later does not count.
///
/// An armed touch builds up [progress] towards its peek, at a [rate] set by
/// how hard it is pressed ([rateFor]): from [slowestOpen] just above
/// [FirmPress.releaseThreshold] to [fastestOpen] at
/// [FirmPress.hardestPressure]. Below the release level the progress drains
/// over [drainTime], and pressing harder again rises on from what is left.
/// Where the screen reports no usable pressure (a deep press alone arms it)
/// the progress rises at the one rate that reaches the top [peekHold] after
/// the finger went down. A touch whose progress reaches 1 calls [onPeek],
/// plays the heavy haptic and sets [firmFired]. While the progress rises a
/// haptic builds with it ([Haptics.chatPeekRamp]), stopped the moment it
/// does not. [changes] notifies as a touch goes down, is armed, changes
/// pace, is released, taken by a long press or a scroll, peeks and lifts,
/// which a `FirmPressCircle` follows to show the press. The widget
/// then has to take its long press and tap away for the rest of the touch (a
/// rebuild that leaves out those handlers removes their recognizers, and a
/// lift must not open the chat).
///
/// Its long press falls due earlier than that, and waits: [claimLongPress]
/// answers false and keeps the action it is given. The recognizer has won the
/// gesture arena by then, so neither a scroll nor a tap can take the touch.
/// The touch stops being armed, and an action that waits runs at once, when
///
/// - its progress has drained, under [FirmPress.releaseThreshold],
/// - the finger moves past the touch slop or lifts,
/// - another finger goes down, or
/// - the gate becomes disabled.
///
/// So the touch goes on as an ordinary long press, from which the same finger
/// can drag. A cancelled touch and a widget that goes away drop the action.
///
/// Where the screen reports no usable pressure, a long press that was never
/// armed and is then held still for [extendedHold] more calls [onPeek] with
/// `afterLongPress`, so a peek stays reachable. A mouse never peeks this way;
/// its right-click menu is the way there.
class FirmPressGate {
  /// How long after a long press the finger must stay put to peek, where
  /// the screen reports no usable pressure.
  static const extendedHold = Duration(milliseconds: 600);

  /// How long after the finger goes down its pressure may reach
  /// [FirmPress.pressureThreshold] and arm the touch.
  static const pressureWindow = Duration(milliseconds: 400);

  /// How long after the finger goes down an armed touch peeks where the
  /// screen reports no usable pressure: three times the 300 ms by which
  /// every firm press measured on a Pixel 10 Pro had crossed
  /// [FirmPress.pressureThreshold] (see the table there), so that only a
  /// press that is kept up peeks.
  static const peekHold = Duration(milliseconds: 900);

  /// How long a press held just above [FirmPress.releaseThreshold] takes to
  /// open its peek once armed: long enough that a press which is firm but
  /// light (just over [FirmPress.pressureThreshold], about 0.94 s from
  /// arming) opens no sooner than about 1.2 s after touch-down.
  static const slowestOpen = Duration(milliseconds: 1300);

  /// How long a press at [FirmPress.hardestPressure] or more takes to open
  /// its peek once armed. The measured firm press (190 at 300 ms rising to
  /// 218) then opens at about 0.86 s, close to [peekHold], which it was
  /// tuned on.
  static const fastestOpen = Duration(milliseconds: 450);

  /// How long full progress takes to drain under
  /// [FirmPress.releaseThreshold]; a long press that waits takes the touch
  /// once it has.
  static const drainTime = Duration(milliseconds: 300);

  /// How fast, in progress per second, a touch at [pressure] (a fraction
  /// of the screen's range) moves towards its peek: negative under
  /// [FirmPress.releaseThreshold] (draining over [drainTime]), and above it
  /// rising from 1 / [slowestOpen] to 1 / [fastestOpen] at
  /// [FirmPress.hardestPressure] with the square of how far between the two
  /// the pressure lies. The square keeps presses just over the arming
  /// level slow and gives the speed to the top of the range, where only
  /// presses meant to be firm go; it starts flat, so the sensor's jitter
  /// near the release level barely changes the pace.
  static double rateFor(double pressure) {
    if (pressure < FirmPress.releaseThreshold) {
      return -1e6 / drainTime.inMicroseconds;
    }
    final x =
        ((pressure - FirmPress.releaseThreshold) /
                (FirmPress.hardestPressure - FirmPress.releaseThreshold))
            .clamp(0.0, 1.0);
    final slowest = 1e6 / slowestOpen.inMicroseconds;
    final fastest = 1e6 / fastestOpen.inMicroseconds;
    return slowest + (fastest - slowest) * x * x;
  }

  /// How far the predicted end of the progress may move before the haptic
  /// is sent again (see [Haptics.chatPeekRamp]) or a `FirmPressCircle`
  /// sets out anew: each restart replaces what is playing, so neither
  /// follows the sensor's small changes, which come with every frame.
  static const rampTolerance = Duration(milliseconds: 40);

  final FirmPress _service;
  final bool Function() _enabled;
  final double? Function() _touchSlop;
  final FirmPressPeek onPeek;

  /// [touchSlop] answers the device's touch slop, past which a list scrolls
  /// with the finger (`MediaQuery.gestureSettingsOf`).

  FirmPressGate({
    required this.onPeek,
    bool Function()? enabled,
    double? Function()? touchSlop,
    FirmPress? service,
  }) : _service = service ?? FirmPress.instance,
       _enabled = enabled ?? (() => true),
       _touchSlop = touchSlop ?? (() => null);

  int? _pointer;
  Offset _downPosition = Offset.zero;
  Offset _position = Offset.zero;
  Duration _downTime = Duration.zero;
  bool _longPress = false;
  bool _firm = false;
  Timer? _holdTimer;

  /// Runs until the progress reaches 1, or drains to 0, at its [rate].
  Timer? _progressTimer;

  double _progress = 0;
  double _rate = 0;

  /// When, by the clock of the touch's events, [_progress] was last brought
  /// up to date.
  Duration _progressTime = Duration.zero;

  /// When, by the clock of the touch's events, the haptic that was sent
  /// last ends; null while none plays.
  Duration? _rampEnd;

  /// The time stamp of the touch's latest event.
  Duration _lastTime = Duration.zero;

  /// How long after touch-down the touch was last armed.

  final _changes = _Changes();

  /// The touch's last pressure, to see whether it varies and whether it is
  /// firm.
  double? _lastPressure;

  /// Whether the touch can no longer become armed: it has moved past the
  /// touch slop, or another finger is or was down.
  bool _barred = false;

  bool _armed = false;

  /// The long press that waits for an armed touch to peek or be released.
  VoidCallback? _waiting;

  /// Whether the current touch counts as pressed firmly and has yet to be
  /// held long enough to peek.
  bool get armed => _armed;

  /// Whether the current or last touch was taken as a firm press. It stays
  /// set after the finger lifts, until the next one goes down.
  bool get firmFired => _firm;

  /// How far the armed touch has come towards its peek, from 0 to 1, as of
  /// its latest event or timer. [rate] tells how it goes on from there.
  double get progress => _progress;

  /// How fast [progress] moves while armed, per second: positive while it
  /// rises, negative while it drains.
  double get rate => _rate;

  /// When, by the clock of the touch's events, [progress] was last brought
  /// up to date.
  Duration get progressTime => _progressTime;

  /// Whether the finger of the current touch is still down.
  bool get touching => _pointer != null;

  /// Notifies when a touch goes down, lifts or is cancelled, and when
  /// [armed], [firmFired], [barred] or [longPressClaimed] changes. Never
  /// notifies during a build; it follows pointer events, timers and platform
  /// calls.
  Listenable get changes => _changes;

  /// How many touches (not mouse or trackpad presses) have gone down on this
  /// gate, so a listener can tell a new touch from the last one.
  int get touches => _touches;
  int _touches = 0;

  /// Whether the latest press on this gate came from a finger or stylus
  /// rather than a mouse or trackpad. Before any press, whether the
  /// platform is a phone's.
  bool get touchInput => _touchInput;
  bool _touchInput =
      !kIsWeb &&
      (defaultTargetPlatform == TargetPlatform.android ||
          defaultTargetPlatform == TargetPlatform.iOS);

  /// Whether the current or last touch can no longer become armed: it moved
  /// past the touch slop, or another finger is or was down.
  bool get barred => _barred;

  /// Whether a long press took the current or last touch, at once or after
  /// waiting for an armed touch to be released.
  bool get longPressClaimed => _longPress;

  /// Whether the last touch ended in a cancel rather than a lift.
  bool get cancelled => _cancelled;
  bool _cancelled = false;

  /// Where, in global coordinates, the finger of the current or last touch
  /// went down.
  Offset get downPosition => _downPosition;

  void _notify() => _changes.notify();

  void pointerDown(PointerDownEvent event) {
    // A second finger on the same widget.
    if (event.pointer != _pointer) _release();
    final second = _pointer != null && event.pointer != _pointer;
    _end();
    if (_firm) {
      _firm = false;
      _notify();
    }
    _longPress = false;
    _cancelled = false;
    _lastPressure = null;
    _touchInput =
        event.kind != PointerDeviceKind.mouse &&
        event.kind != PointerDeviceKind.trackpad;
    if (!_touchInput) return;
    _touches++;
    _barred = second || _service._touched.isNotEmpty;
    _service._touched.add(this);
    GestureBinding.instance.pointerRouter.addGlobalRoute(_anyPointer);
    _pointer = event.pointer;
    _downPosition = _position = event.position;
    _downTime = _lastTime = event.timeStamp;
    if (_service.supported && _enabled()) _service._gates.add(this);
    _notify();
    _checkPressure(event);
  }

  void pointerMove(PointerMoveEvent event) {
    if (event.pointer != _pointer) return;
    _position = event.position;
    _lastTime = event.timeStamp;
    final distance = (_position - _downPosition).distance;
    if (distance > kTouchSlop) {
      _holdTimer?.cancel();
      _holdTimer = null;
    }
    // Never above the slop of the recognizers that share the touch, which is
    // the device's or [kTouchSlop]: none of them may start a drag while the
    // long press it follows is still waiting.
    if (distance > math.min(_touchSlop() ?? kTouchSlop, kTouchSlop)) {
      _bar();
    }
    if (_armed && !_enabled()) _release();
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
    if (_armed) {
      _advance(event.timeStamp, pressure);
      return;
    }
    if (!_service._pressureVaries ||
        pressure < FirmPress.pressureThreshold ||
        event.timeStamp - _downTime > pressureWindow) {
      return;
    }
    _arm(event.timeStamp);
  }

  void pointerUp(PointerUpEvent event) {
    if (event.pointer != _pointer) return;
    _release();
    _end();
    _notify();
  }

  void pointerCancel(PointerCancelEvent event) {
    if (event.pointer != _pointer) return;
    _cancelled = true;
    _end();
    _notify();
  }

  /// Whether nothing says that the touch has eased off.
  bool get _held {
    final pressure = _lastPressure;
    return !_service._pressureVaries ||
        pressure == null ||
        pressure >= FirmPress.releaseThreshold;
  }

  /// Called when the widget's long press fires. Answers whether it may go on:
  /// false when a firm press took the touch first, or while the touch is
  /// [armed], in which case [later] runs in its place if the touch is
  /// released before it peeks.
  bool claimLongPress([VoidCallback? later]) {
    if (_firm) return false;
    if (_armed) {
      _waiting = later ?? () {};
      return false;
    }
    _longPress = true;
    _notify();
    if (_pointer != null && !_service.pressureReliable && _enabled()) {
      _holdTimer?.cancel();
      _holdTimer = Timer(extendedHold, _extendedHold);
    }
    return true;
  }

  void dispose() => _end();

  void _end() {
    final wasArmed = _armed;
    if (_pointer != null) {
      GestureBinding.instance.pointerRouter.removeGlobalRoute(_anyPointer);
    }
    _pointer = null;
    _holdTimer?.cancel();
    _holdTimer = null;
    _stopProgress();
    _armed = false;
    _waiting = null;
    _service._gates.remove(this);
    _service._touched.remove(this);
    if (wasArmed) _notify();
  }

  /// Sees every pointer of the app while a finger is down here.
  void _anyPointer(PointerEvent event) {
    if (event is! PointerDownEvent || event.pointer == _pointer) return;
    _bar();
  }

  /// Keeps the touch from arming, and ends an arming.
  void _bar() {
    final was = _barred;
    _barred = true;
    _release();
    if (!was) _notify();
  }

  /// Arms the touch at [time], by the clock of its events, with its
  /// progress from nothing.
  void _arm(Duration time) {
    if (_armed || _barred || _longPress || _firm || !_enabled()) return;
    _armed = true;
    _progress = 0;
    _progressTime = time;
    final pressure = _lastPressure;
    if (_service._pressureVaries && pressure != null) {
      _setRate(rateFor(pressure));
    } else {
      // No usable pressure: the top [peekHold] after touch-down.
      final left = peekHold - (time - _downTime);
      if (left <= Duration.zero) return _fire();
      _setRate(1e6 / left.inMicroseconds);
    }
  }

  /// Brings the progress up to [time] at the rate it had, then sets the
  /// rate of [pressure].
  void _advance(Duration time, double pressure) {
    final seconds = (time - _progressTime).inMicroseconds / 1e6;
    if (seconds > 0) {
      _progress = (_progress + _rate * seconds).clamp(0.0, 1.0);
      _progressTime = time;
    }
    if (_progress >= 1) return _progressDue();
    if (_progress <= 0 && _rate < 0) return _release();
    _setRate(rateFor(pressure));
  }

  /// Sets [rate] from [_progressTime] on: times the progress's end, sends
  /// or stops the haptic, and tells the listeners.
  void _setRate(double rate) {
    _rate = rate;
    _progressTimer?.cancel();
    if (rate > 0) {
      final left = Duration(
        microseconds: ((1 - _progress) / rate * 1e6).round(),
      );
      _progressTimer = Timer(left, () {
        _progressTime += left;
        _progress = 1;
        _progressDue();
      });
      final end = _progressTime + left;
      final sent = _rampEnd;
      if (sent == null || (end - sent).abs() > rampTolerance) {
        _rampEnd = end;
        Haptics.instance.chatPeekRamp(_progress, left);
      }
    } else {
      final left = Duration(microseconds: (_progress / -rate * 1e6).round());
      _progressTimer = Timer(left, () {
        _progressTime += left;
        _progress = 0;
        _release();
      });
      _stopRamp();
    }
    _notify();
  }

  void _stopRamp() {
    if (_rampEnd == null) return;
    _rampEnd = null;
    Haptics.instance.chatPeekRampStop();
  }

  void _stopProgress() {
    _progressTimer?.cancel();
    _progressTimer = null;
    _stopRamp();
  }

  /// The progress has reached 1: the peek, unless the gate was disabled.
  void _progressDue() {
    // Reached by an event as well as by the timer, which is then still due.
    _progressTimer?.cancel();
    _progressTimer = null;
    if (!_armed) return;
    if (_enabled()) {
      _fire();
    } else {
      _release();
    }
  }

  /// Ends the arming without a peek. A long press that waited takes the
  /// touch.
  void _release() {
    if (!_armed) return;
    _armed = false;
    _stopProgress();
    final waiting = _waiting;
    _waiting = null;
    _notify();
    if (waiting == null) return;
    _longPress = true;
    _notify();
    waiting();
  }

  double? _distanceTo(Offset position) =>
      _pointer == null ? null : (_position - position).distance;

  void _deepPress(Duration? time) {
    if (_pointer == null) return;
    // A deep press from before this finger went down belongs to an earlier
    // touch.
    if (time != null &&
        time > Duration.zero &&
        time + const Duration(milliseconds: 50) < _downTime) {
      return;
    }
    // The deep press's own time where it has one, else the latest event's.
    final at = time != null && time >= _downTime ? time : _lastTime;
    if (_held) _arm(at);
  }

  /// Takes the armed touch as a firm press.
  void _fire() {
    final pointer = _pointer;
    if (pointer == null) return;
    _firm = true;
    _armed = false;
    _waiting = null;
    _progress = 1;
    _service._gates.remove(this);
    _holdTimer?.cancel();
    _holdTimer = null;
    _notify();
    // The ramp ends now; whatever is left of it gives way to the heavy
    // click.
    _stopProgress();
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
    _notify();
    Haptics.instance.chatPeeked();
    onPeek(pointer, _position, afterLongPress: true);
  }
}

class _Changes extends ChangeNotifier {
  void notify() => notifyListeners();
}
