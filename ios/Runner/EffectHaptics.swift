import CoreHaptics
import Flutter
import UIKit

/// Plays message effects' haptics on the Taptic Engine. It is the iOS side
/// of the `chat.fluffy.fluffychat/haptics` channel that
/// lib/utils/effect_haptics.dart drives, and speaks the same four calls as
/// Android's EffectHaptics.kt:
///
/// - `capabilities` answers the primitives this side plays, with how long
///   each lasts in milliseconds, and `amplitudeControl`.
/// - `compose` plays a list of `[primitive, scale, delayMs]`, each delay
///   counted from the end of the primitive before.
/// - `waveform` plays `timings` (milliseconds) with `amplitudes` (0 to 255)
///   one for one, or without them as off and on times in turn, off first.
/// - `predefined` plays `click`, `heavyClick` or `tick`.
/// - `peekRamp` plays the vibration that builds while a firm press in the
///   chat list rises towards its peek (lib/utils/firm_press.dart), from
///   progress `from` over `durationMs`, the time left at the press's pace,
///   in place of the one playing. `peekRampStop` stops it at once, if it is
///   still playing.
///
/// Each call becomes one Core Haptics pattern, so its beats keep time with
/// the animation. The four that play answer whether a pattern was started.
final class EffectHaptics {
  static let shared = EffectHaptics()

  private var channel: FlutterMethodChannel?
  private var engine: CHHapticEngine?

  /// The peek ramp playing now, and when it ends; nil when none plays.
  private var rise: (player: CHHapticPatternPlayer, end: Date)?

  /// What a primitive is on the Taptic Engine: a tap, or a short vibration
  /// whose strength glides from `from` to `to`.
  private struct Primitive {
    let duration: TimeInterval
    let intensity: Float
    let sharpness: Float
    /// Start and end strength of a ramp, as shares of `intensity`. Nil for
    /// a tap.
    let ramp: (from: Float, to: Float)?
  }

  /// The primitives by the names the Dart side knows them by. Low sharpness
  /// reads as a dull thump and high sharpness as a crisp tick, which is how
  /// Android's thud, click and tick differ from one another.
  private static let primitives: [String: Primitive] = [
    "thud": Primitive(duration: 0.030, intensity: 1.0, sharpness: 0.1, ramp: nil),
    "click": Primitive(duration: 0.020, intensity: 0.8, sharpness: 0.6, ramp: nil),
    "tick": Primitive(duration: 0.010, intensity: 0.5, sharpness: 0.9, ramp: nil),
    "lowTick": Primitive(duration: 0.015, intensity: 0.4, sharpness: 0.2, ramp: nil),
    "quickRise": Primitive(duration: 0.150, intensity: 1.0, sharpness: 0.4, ramp: (0.1, 1.0)),
    "slowRise": Primitive(duration: 0.500, intensity: 1.0, sharpness: 0.3, ramp: (0.05, 1.0)),
    "quickFall": Primitive(duration: 0.100, intensity: 1.0, sharpness: 0.4, ramp: (1.0, 0.1)),
    "spin": Primitive(duration: 0.133, intensity: 0.6, sharpness: 0.7, ramp: (0.5, 1.0)),
  ]

  func attach(to messenger: FlutterBinaryMessenger) {
    let channel = FlutterMethodChannel(
      name: "chat.fluffy.fluffychat/haptics",
      binaryMessenger: messenger
    )
    channel.setMethodCallHandler { [weak self] call, result in
      guard let self = self else {
        result(false)
        return
      }
      switch call.method {
      case "capabilities":
        result(self.capabilities())
      case "compose":
        result(self.play(self.composition(call.arguments as? [Any] ?? [])))
      case "waveform":
        let arguments = call.arguments as? [String: Any]
        let timings = (arguments?["timings"] as? [NSNumber]) ?? []
        let amplitudes = arguments?["amplitudes"] as? [NSNumber]
        result(self.play(self.waveform(timings: timings, amplitudes: amplitudes)))
      case "predefined":
        result(self.play(self.predefined(call.arguments as? String)))
      case "peekRamp":
        let arguments = call.arguments as? [String: Any]
        result(
          self.peekRamp(
            from: (arguments?["from"] as? NSNumber)?.floatValue ?? 0,
            durationMs: (arguments?["durationMs"] as? NSNumber)?.intValue ?? 0
          )
        )
      case "peekRampStop":
        self.stopRise()
        result(nil)
      default:
        result(FlutterMethodNotImplemented)
      }
    }
    self.channel = channel
  }

  private var supportsHaptics: Bool {
    CHHapticEngine.capabilitiesForHardware().supportsHaptics
  }

  private func capabilities() -> [String: Any] {
    // An iPad has no Taptic Engine: no primitives and no strength control
    // leaves the Dart side nothing to plan.
    guard supportsHaptics else {
      return ["primitives": [String: Int](), "amplitudeControl": false]
    }
    var durations: [String: Int] = [:]
    for (name, primitive) in EffectHaptics.primitives {
      durations[name] = Int((primitive.duration * 1000).rounded())
    }
    return ["primitives": durations, "amplitudeControl": true]
  }

  // MARK: Patterns

  private func events(
    for primitive: Primitive,
    scale: Float,
    at time: TimeInterval
  ) -> [CHHapticEvent] {
    let sharpness = CHHapticEventParameter(
      parameterID: .hapticSharpness,
      value: primitive.sharpness
    )
    guard let ramp = primitive.ramp else {
      return [
        CHHapticEvent(
          eventType: .hapticTransient,
          parameters: [
            CHHapticEventParameter(
              parameterID: .hapticIntensity,
              value: primitive.intensity * scale
            ),
            sharpness,
          ],
          relativeTime: time
        )
      ]
    }
    // A ramp is a run of short vibrations, each a step stronger or weaker
    // than the last. Event parameters cannot change within one event, and a
    // parameter curve would scale every other event of the pattern too.
    let steps = max(2, Int((primitive.duration / 0.025).rounded()))
    let length = primitive.duration / Double(steps)
    return (0..<steps).map { index in
      let share = Float(index) / Float(steps - 1)
      let level = ramp.from + (ramp.to - ramp.from) * share
      return CHHapticEvent(
        eventType: .hapticContinuous,
        parameters: [
          CHHapticEventParameter(
            parameterID: .hapticIntensity,
            value: primitive.intensity * level * scale
          ),
          sharpness,
        ],
        relativeTime: time + Double(index) * length,
        duration: length
      )
    }
  }

  private func composition(_ steps: [Any]) -> [CHHapticEvent] {
    var events: [CHHapticEvent] = []
    var cursor: TimeInterval = 0
    for step in steps {
      guard let fields = step as? [Any],
        let name = fields.first as? String,
        let primitive = EffectHaptics.primitives[name]
      else { return [] }
      let scale = min(1, max(0, (fields.count > 1 ? fields[1] as? NSNumber : nil)?.floatValue ?? 1))
      let delay = max(0, (fields.count > 2 ? fields[2] as? NSNumber : nil)?.doubleValue ?? 0) / 1000
      cursor += delay
      events += self.events(for: primitive, scale: scale, at: cursor)
      cursor += primitive.duration
    }
    return events
  }

  private func waveform(timings: [NSNumber], amplitudes: [NSNumber]?) -> [CHHapticEvent] {
    if let amplitudes = amplitudes, amplitudes.count != timings.count { return [] }
    var events: [CHHapticEvent] = []
    var cursor: TimeInterval = 0
    for (index, timing) in timings.enumerated() {
      let length = max(0, timing.doubleValue) / 1000
      // Without amplitudes the timings are off and on times in turn, off
      // first, at one strength.
      let level: Float
      if let amplitudes = amplitudes {
        level = min(1, max(0, amplitudes[index].floatValue / 255))
      } else {
        level = index % 2 == 1 ? 0.7 : 0
      }
      if level > 0 && length > 0 {
        events.append(
          CHHapticEvent(
            eventType: .hapticContinuous,
            parameters: [
              CHHapticEventParameter(parameterID: .hapticIntensity, value: level),
              CHHapticEventParameter(parameterID: .hapticSharpness, value: 0.4),
            ],
            relativeTime: cursor,
            duration: length
          )
        )
      }
      cursor += length
    }
    return events
  }

  private func predefined(_ name: String?) -> [CHHapticEvent] {
    let primitive: Primitive?
    switch name {
    case "heavyClick": primitive = EffectHaptics.primitives["thud"]
    case "tick": primitive = EffectHaptics.primitives["tick"]
    case "click": primitive = EffectHaptics.primitives["click"]
    default: primitive = nil
    }
    guard let primitive = primitive else { return [] }
    return events(for: primitive, scale: 1, at: 0)
  }

  // MARK: Peek ramp

  /// The strength at the start of a peek ramp's progress, barely felt, and
  /// as the peek opens, moderate, under the peek's heavy click: 18 and 140
  /// of 255, the amplitudes of Android's PeekRamp.kt.
  static let riseFirstIntensity: Float = 18 / 255
  static let riseLastIntensity: Float = 140 / 255

  /// The strength at `progress` (0 to 1): straight from first to last.
  static func riseIntensity(_ progress: Float) -> Float {
    let p = min(1, max(0, progress))
    return riseFirstIntensity + (riseLastIntensity - riseFirstIntensity) * p
  }

  /// The ramp from progress `from` to 1 over `duration` seconds: one
  /// continuous event, whose strength an intensity curve takes from
  /// `riseIntensity(from)` to `riseLastIntensity` without a break, so there
  /// is no step to feel between strengths.
  static func risePattern(from: Float, duration: TimeInterval) throws -> CHHapticPattern {
    let event = CHHapticEvent(
      eventType: .hapticContinuous,
      parameters: [
        CHHapticEventParameter(parameterID: .hapticIntensity, value: 1),
        CHHapticEventParameter(parameterID: .hapticSharpness, value: 0.3),
      ],
      relativeTime: 0,
      duration: duration
    )
    let curve = CHHapticParameterCurve(
      parameterID: .hapticIntensityControl,
      controlPoints: [
        CHHapticParameterCurve.ControlPoint(relativeTime: 0, value: riseIntensity(from)),
        CHHapticParameterCurve.ControlPoint(relativeTime: duration, value: riseLastIntensity),
      ],
      relativeTime: 0
    )
    return try CHHapticPattern(events: [event], parameterCurves: [curve])
  }

  private func peekRamp(from: Float, durationMs: Int) -> Bool {
    guard durationMs > 0 else {
      stopRise()
      return false
    }
    let duration = TimeInterval(durationMs) / 1000
    let pattern: CHHapticPattern
    do {
      pattern = try EffectHaptics.risePattern(from: from, duration: duration)
    } catch {
      NSLog("Seam: no peek ramp pattern: \(error)")
      stopRise()
      return false
    }
    guard supportsHaptics else {
      stopRise()
      return false
    }
    do {
      let player = try startedEngine().makePlayer(with: pattern)
      // The one playing stops as this one starts, both at once.
      stopRise()
      try player.start(atTime: CHHapticTimeImmediate)
      rise = (player, Date().addingTimeInterval(duration))
      return true
    } catch {
      NSLog("Seam: peek ramp not played: \(error)")
      engine = nil
      stopRise()
      return false
    }
  }

  /// Stops a ramp that is still playing. The peek's heavy click plays
  /// through UIKit's feedback generator, not this engine, so it is left
  /// alone, and a ramp that has ended is not stopped at all.
  private func stopRise() {
    guard let rise = rise else { return }
    self.rise = nil
    if rise.end > Date() {
      try? rise.player.stop(atTime: CHHapticTimeImmediate)
    }
  }

  // MARK: Engine

  private func startedEngine() throws -> CHHapticEngine {
    if let engine = engine {
      try engine.start()
      return engine
    }
    let engine = try CHHapticEngine()
    // The effects' sounds, where they have any, come from Flutter; an engine
    // that plays haptics only leaves the audio session alone.
    engine.playsHapticsOnly = true
    // The engine stops itself when idle and start() brings it back, so it
    // draws no power between effects.
    engine.isAutoShutdownEnabled = true
    engine.resetHandler = { [weak self] in
      // The system rebuilt the haptic server; the engine it left behind is
      // unusable.
      self?.engine = nil
    }
    try engine.start()
    self.engine = engine
    return engine
  }

  /// Starts `events` as one pattern; false when nothing was started.
  private func play(_ events: [CHHapticEvent]) -> Bool {
    guard supportsHaptics, !events.isEmpty else { return false }
    do {
      let engine = try startedEngine()
      let pattern = try CHHapticPattern(events: events, parameters: [])
      let player = try engine.makePlayer(with: pattern)
      try player.start(atTime: CHHapticTimeImmediate)
      return true
    } catch {
      engine = nil
      return false
    }
  }
}
