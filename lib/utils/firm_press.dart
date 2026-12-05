// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';

import 'package:fluffychat/utils/haptics.dart';
import 'package:fluffychat/utils/platform_infos.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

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
  /// a firm press: 170 of 255, which is 0.667.
  ///
  /// Measured with `getevent` on a Pixel 10 Pro (`synaptics_tcm_touch`,
  /// `ABS_MT_PRESSURE` 0 to 255), three touches each:
  ///
  /// | Touch | at 150 ms | at 300 ms | peak |
  /// |---|---|---|---|
  /// | normal long press | 131, 108, 118 | 157, 129, 132 | 178, 152, 154, only at 0.65 to 0.70 s |
  /// | firm press | 159, 170, 168 | 192, 190, 185 | 218, 210, 200 |
  ///
  /// 170 is the middle firm press at 150 ms, so one of the three arms by
  /// then and all of them (185 and up at 300 ms) by 300 ms. It lies 13 above
  /// the hardest normal touch within its first 400 ms (157), the
  /// [FirmPressGate.pressureWindow] in which a touch may arm. A normal press
  /// reaches 178 at most, and only after 650 ms: outside the window, and
  /// after its long press has taken the touch at 500 ms.
  static const double pressureThreshold = 170 / 255;

  /// The pressure below which an armed touch is no longer held firmly, and
  /// its progress towards the peek drains (see [FirmPressGate.rateFor]):
  /// 160 of 255, which is 0.627.
  ///
  /// It lies 10 under [pressureThreshold], so that a touch that has just
  /// crossed that is not let go by the sensor's jitter, and just above the
  /// hardest normal touch at 300 ms (157), so that easing a firm press off
  /// to a normal one's pressure does let it go. The figures are the table's
  /// on [pressureThreshold].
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

  /// Whether a firm press has the finger that is down, see
  /// [FirmPressGate.holding]: whatever else follows that finger, such as a
  /// chat list row's swipe, leaves it alone meanwhile.
  bool get holding => _touched.any((gate) => gate.holding);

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
/// it and it is not [barred]: its pressure reaching
/// [FirmPress.pressureThreshold] within [pressureWindow] of going down, which
/// counts only where the screen reports a real pressure range that varies
/// ([FirmPress.pressureReliable]), and a deep press. A normal touch whose
/// pressure builds up later does not count.
///
/// A thumb pressed in firmly shifts as it flattens, and past the touch slop
/// (8 dp on a Pixel) a list takes the touch to scroll, and the widget's tap
/// and long press give it up. That does not end the firm press: the list
/// scrolls with the finger, keeping it over the same part of the widget,
/// and the gate goes on following it. The touch is barred once the finger
/// has moved [driftTolerance] from where it went down (a deliberate scroll
/// or fling does within its first few frames) or has left the widget (see
/// [areaOf]). Once the touch is armed the gate is [holding]: it holds the
/// lists around the widget still (see [listsAround]) until the arming ends
/// without a peek or the finger lifts, so the widget stays under the
/// finger, as it does under iOS's Haptic Touch. A scroll that this stopped
/// does not start again for the rest of the touch.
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
/// pace, is released, taken by a long press, barred, peeks and lifts,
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
/// - the finger moves [driftTolerance] away, leaves the widget, or lifts,
/// - another finger goes down, or
/// - the gate becomes disabled.
///
/// So the touch goes on as an ordinary long press, from which the same finger
/// can drag. A cancelled touch and a widget that goes away drop the action.
/// A touch that a list took to scroll before its long press fell due has
/// none: let go, it ends as nothing.
///
/// Where the screen reports no usable pressure, a long press that was never
/// armed and is then held still for [extendedHold] more calls [onPeek] with
/// `afterLongPress`, so a peek stays reachable. Meanwhile a haptic builds
/// from nothing over [extendedHold] ([Haptics.chatPeekRamp]), stopped the
/// moment the hold is given up (the finger lifts or moves past the touch
/// slop, the touch is cancelled, another finger goes down on the widget, or
/// the widget goes away) and ended by the heavy haptic of the peek. A mouse
/// never peeks this way; its right-click menu is the way there.
class FirmPressGate {
  /// How long after a long press the finger must stay put to peek, where
  /// the screen reports no usable pressure. The haptic that builds towards
  /// the peek meanwhile lasts as long.
  static const extendedHold = Duration(milliseconds: 600);

  /// How long after the finger goes down its pressure may reach
  /// [FirmPress.pressureThreshold] and arm the touch.
  ///
  /// Every firm press measured is over the threshold by 300 ms (see the
  /// table on [FirmPress.pressureThreshold]), so a longer window would arm
  /// none of them sooner. It would reach into the time a normal press
  /// climbs towards its peak: the hardest normal press measured, 157 at
  /// 300 ms, was at 165 by 500 ms, 5 under the threshold, where up to
  /// 400 ms it stays 13 under.
  static const pressureWindow = Duration(milliseconds: 400);

  /// How far, in logical pixels, the finger may move from where it went
  /// down before the touch can no longer be a firm press: 36, twice
  /// [kTouchSlop].
  ///
  /// A list takes a touch to scroll once it moves past the device's touch
  /// slop, 8 dp on a Pixel (about 1.3 mm), which the contact of a thumb
  /// pressed in firmly easily shifts by. 36 dp, about 5.7 mm, is four and a
  /// half times that, so such a shift does not end the press, while a
  /// scroll or fling meant as one is past it within its first few frames,
  /// before a firm press's pressure could arm it (a normal touch is at 131
  /// at most by 150 ms). Until the touch is armed the list scrolls with the
  /// finger, by at most 28 dp on a Pixel (36 less its slop).
  static const double driftTolerance = 2 * kTouchSlop;

  /// How long after the finger goes down an armed touch peeks where the
  /// screen reports no usable pressure: three times the 300 ms by which
  /// every firm press measured on a Pixel 10 Pro had crossed
  /// [FirmPress.pressureThreshold] (see the table there), so that only a
  /// press that is kept up peeks.
  static const peekHold = Duration(milliseconds: 900);

  /// How long a press held just above [FirmPress.releaseThreshold] takes to
  /// open its peek once armed: long enough that a press which is firm but
  /// light (just over [FirmPress.pressureThreshold], about 1.22 s from
  /// arming) opens no sooner than about 1.3 s after touch-down.
  static const slowestOpen = Duration(milliseconds: 1300);

  /// How long a press at [FirmPress.hardestPressure] or more takes to open
  /// its peek once armed. The measured firm press (170 at 150 ms, 190 at
  /// 300 ms rising to 218) then opens at about 0.79 s, a little sooner than
  /// [peekHold], which it was tuned on.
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
  final Rect? Function() _area;
  final Iterable<ScrollPosition> Function() _lists;
  final FirmPressPeek onPeek;

  /// [touchSlop] answers the device's touch slop, past which a list scrolls
  /// with the finger (`MediaQuery.gestureSettingsOf`). [area] answers where
  /// the widget is on screen now, in global coordinates (see [areaOf]), and
  /// [lists] the scroll positions of the lists it lies in (see [listsAround]),
  /// which the gate holds still while it is [holding].
  FirmPressGate({
    required this.onPeek,
    bool Function()? enabled,
    double? Function()? touchSlop,
    Rect? Function()? area,
    Iterable<ScrollPosition> Function()? lists,
    FirmPress? service,
  }) : _service = service ?? FirmPress.instance,
       _enabled = enabled ?? (() => true),
       _touchSlop = touchSlop ?? (() => null),
       _area = area ?? (() => null),
       _lists = lists ?? (() => const []);

  /// Where [context]'s render box is on screen, in global coordinates, or
  /// null while it has none.
  static Rect? areaOf(BuildContext context) {
    final box = context.findRenderObject();
    if (box is! RenderBox || !box.attached || !box.hasSize) return null;
    return MatrixUtils.transformRect(
      box.getTransformTo(null),
      Offset.zero & box.size,
    );
  }

  /// The scroll positions of every list [context] lies in, innermost first.
  static List<ScrollPosition> listsAround(BuildContext context) => [
    for (
      var list = context.findAncestorStateOfType<ScrollableState>();
      list != null;
      list = list.context.findAncestorStateOfType<ScrollableState>()
    )
      list.position,
  ];

  int? _pointer;
  Offset _downPosition = Offset.zero;
  Offset _position = Offset.zero;
  Duration _downTime = Duration.zero;
  bool _longPress = false;
  bool _firm = false;
  Timer? _holdTimer;

  /// Whether the haptic of a long press held on towards its peek was sent
  /// and not yet stopped.
  bool _holdRamp = false;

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

  final _changes = _Changes();

  /// The lists held still while [holding], each with its own hold.
  final List<_ListHold> _holds = [];

  /// The touch's last pressure, to see whether it varies and whether it is
  /// firm.
  double? _lastPressure;

  /// Whether the touch can no longer become armed: it has moved
  /// [driftTolerance] away or left the widget, or another finger is or was
  /// down.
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

  /// Whether a mouse or trackpad press can peek after a long hold: on macOS,
  /// where the platform's own peek comes from a press (Force Touch). Elsewhere
  /// they never peek, and right-click opens the row's menu.
  static bool get holdsPointerPresses => PlatformInfos.isMacOS;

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
  /// [driftTolerance] away or off the widget's area, or another finger is or
  /// was down.
  bool get barred => _barred;

  /// Whether the finger of the current or last touch has moved past the
  /// touch slop, where a list takes the touch to scroll and the widget's tap
  /// and long press give it up: lifted, it was no tap.
  bool get moved => _moved;
  bool _moved = false;

  /// Whether a firm press has the touch: it is armed, or has peeked and the
  /// finger is still down. Meanwhile the gate holds the lists around the
  /// widget still, and [FirmPress.holding] tells whatever else follows the
  /// finger to leave it alone.
  bool get holding => _pointer != null && (_armed || _firm);

  /// Whether a long press took the current or last touch, at once or after
  /// waiting for an armed touch to be released.
  bool get longPressClaimed => _longPress;

  /// Whether the last touch ended in a cancel rather than a lift.
  bool get cancelled => _cancelled;
  bool _cancelled = false;

  /// Where, in global coordinates, the finger of the current or last touch
  /// went down.
  Offset get downPosition => _downPosition;

  void _notify() {
    _holdLists();
    _changes.notify();
  }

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
    _moved = false;
    _lastPressure = null;
    _touchInput =
        event.kind != PointerDeviceKind.mouse &&
        event.kind != PointerDeviceKind.trackpad;
    // A mouse or trackpad press is followed only on macOS, where holding it
    // on after the long press peeks ([claimLongPress]) as a touch does on a
    // screen without varying pressure. Flutter's macOS embedding reports no
    // pressure for them, so a Force Touch click never arms.
    if (!_touchInput && !holdsPointerPresses) return;
    if (_touchInput) _touches++;
    _barred = second || _service._touched.isNotEmpty;
    _service._touched.add(this);
    GestureBinding.instance.pointerRouter.addGlobalRoute(_anyPointer);
    _pointer = event.pointer;
    _downPosition = _position = event.position;
    _downTime = _lastTime = event.timeStamp;
    // Android's deep press classifies touches only.
    if (_touchInput && _service.supported && _enabled()) {
      _service._gates.add(this);
    }
    _notify();
    _checkPressure(event);
  }

  void pointerMove(PointerMoveEvent event) {
    if (event.pointer != _pointer) return;
    _position = event.position;
    _lastTime = event.timeStamp;
    final distance = (_position - _downPosition).distance;
    if (distance > kTouchSlop) _cancelHold();
    // The slop of the recognizers that share the touch: the device's, or
    // [kTouchSlop].
    if (distance > (_touchSlop() ?? kTouchSlop)) _moved = true;
    if (distance > driftTolerance || !_onArea(_position)) _bar();
    if (_armed && !_enabled()) _release();
    _checkPressure(event);
  }

  /// Whether [position] lies on the widget, where it is now; true while
  /// that is not known.
  bool _onArea(Offset position) => _area()?.contains(position) ?? true;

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
      _cancelHold();
      _holdTimer = Timer(extendedHold, _extendedHold);
      _holdRamp = true;
      Haptics.instance.chatPeekRamp(0, extendedHold);
    }
    return true;
  }

  void dispose() {
    // The widget goes away while the tree is locked: the lists it held are
    // let go once the frame is done, as letting go may notify their
    // listeners.
    final holds = List.of(_holds);
    _holds.clear();
    _end();
    if (holds.isEmpty) return;
    scheduleMicrotask(() {
      for (final hold in holds) {
        hold.release();
      }
    });
  }

  void _end() {
    final wasArmed = _armed;
    if (_pointer != null) {
      GestureBinding.instance.pointerRouter.removeGlobalRoute(_anyPointer);
    }
    _pointer = null;
    _cancelHold();
    _stopProgress();
    _armed = false;
    _waiting = null;
    _service._gates.remove(this);
    _service._touched.remove(this);
    _holdLists();
    if (wasArmed) _notify();
  }

  /// Sees every pointer of the app while a finger is down here, after the
  /// recognizers have.
  void _anyPointer(PointerEvent event) {
    if (event.pointer != _pointer) {
      if (event is PointerDownEvent) _bar();
      return;
    }
    // A list whose drag started with this event took its hold over; it is
    // taken back before the drag moves it.
    if (holding) _holdLists();
  }

  /// Holds the lists around the widget still while [holding], taking back
  /// any that a drag or a scroll of the app took over meanwhile, and lets
  /// them go once it is not.
  void _holdLists() {
    if (!holding) {
      for (final hold in _holds) {
        hold.release();
      }
      _holds.clear();
      return;
    }
    if (_holds.isNotEmpty && _holds.every((hold) => hold.held)) return;
    final lists = _lists().toList();
    for (final hold in _holds) {
      // One no longer around the widget, or gone, is left as it is.
      if (lists.remove(hold.position)) hold.retake();
    }
    _holds.addAll(lists.map(_ListHold.new));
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
    _cancelHold();
    _notify();
    // The ramp ends now; whatever is left of it gives way to the heavy
    // click.
    _stopProgress();
    Haptics.instance.chatPeeked();
    onPeek(pointer, _position, afterLongPress: false);
  }

  /// Ends the wait of a long press held on towards its peek, and its
  /// haptic.
  void _cancelHold() {
    _holdTimer?.cancel();
    _holdTimer = null;
    _stopHoldRamp();
  }

  void _stopHoldRamp() {
    if (!_holdRamp) return;
    _holdRamp = false;
    Haptics.instance.chatPeekRampStop();
  }

  void _extendedHold() {
    _holdTimer = null;
    // The ramp ends now and gives way to the heavy click.
    _stopHoldRamp();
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

/// A list a firm press holds still: its [position] is in a hold of the
/// press's own, which [release] ends. A drag of the list, or a scroll the
/// app starts, takes the position over and ends the hold; [retake] takes it
/// back, which also ends that drag for the rest of the touch.
class _ListHold {
  _ListHold(this.position) {
    _take();
  }

  final ScrollPosition position;
  ScrollHoldController? _controller;

  /// Whether the hold is still in place.
  bool get held => _controller != null;

  void _take() {
    late final ScrollHoldController controller;
    controller = position.hold(() {
      if (_controller == controller) _controller = null;
    });
    _controller = controller;
  }

  void retake() {
    if (!held) _take();
  }

  /// Lets the list go, to settle where it is.
  void release() {
    final controller = _controller;
    _controller = null;
    controller?.cancel();
  }
}
