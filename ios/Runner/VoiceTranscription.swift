import Foundation
import Speech

#if canImport(Flutter)
import Flutter
#elseif canImport(FlutterMacOS)
import FlutterMacOS
#endif

/// Transcribes a voice message file with Apple's Speech framework, on this
/// device only. iOS and macOS both compile this file (the macOS project
/// lists it from here).
///
/// Every request sets `requiresOnDeviceRecognition`, and a language whose
/// recognizer cannot work without a network is reported as unavailable, so
/// no audio is ever sent to Apple's servers.
enum OnDeviceSpeech {
  enum Failure: Error {
    /// The user turned speech recognition off for the app.
    case denied
    /// Speech recognition is blocked on this device (Screen Time, a profile).
    case restricted
    /// None of the user's languages can be recognized on this device; the
    /// first of them is named.
    case unavailable(language: String)
    case failed(String)
  }

  /// The recognizer for the first of [languages] (the user's preferred
  /// languages, in order) that this device recognizes without a network.
  static func onDeviceRecognizer(
    for languages: [String] = Locale.preferredLanguages
  ) -> SFSpeechRecognizer? {
    for language in languages {
      if let recognizer = SFSpeechRecognizer(locale: Locale(identifier: language)),
        recognizer.supportsOnDeviceRecognition
      {
        return recognizer
      }
    }
    return nil
  }

  /// Asks for speech recognition the first time, then answers from the
  /// stored decision. Calls back on the main queue.
  static func authorize(_ done: @escaping (SFSpeechRecognizerAuthorizationStatus) -> Void) {
    let status = SFSpeechRecognizer.authorizationStatus()
    guard status == .notDetermined else {
      done(status)
      return
    }
    SFSpeechRecognizer.requestAuthorization { status in
      DispatchQueue.main.async { done(status) }
    }
  }

  // Jobs are kept here until they finish: the recognizer and its task must
  // outlive the call that started them.
  private static var running: [ObjectIdentifier: Job] = [:]

  /// Transcribes the audio file at [url] (any format AVFoundation reads; the
  /// app hands it 16 kHz WAV decoded from Ogg Opus). Calls back once, on the
  /// main queue. Speech that is not there gives an empty transcript.
  static func transcribe(
    _ url: URL,
    languages: [String] = Locale.preferredLanguages,
    done: @escaping (Result<String, Failure>) -> Void
  ) {
    authorize { status in
      switch status {
      case .authorized:
        break
      case .restricted:
        done(.failure(.restricted))
        return
      default:
        done(.failure(.denied))
        return
      }
      guard let recognizer = onDeviceRecognizer(for: languages) else {
        done(.failure(.unavailable(language: languages.first ?? "")))
        return
      }
      let job = Job(recognizer: recognizer)
      running[ObjectIdentifier(job)] = job
      job.start(url) { result in
        running[ObjectIdentifier(job)] = nil
        done(result)
      }
    }
  }

  private final class Job {
    let recognizer: SFSpeechRecognizer
    var task: SFSpeechRecognitionTask?
    var finished = false

    init(recognizer: SFSpeechRecognizer) {
      self.recognizer = recognizer
    }

    func start(_ url: URL, done: @escaping (Result<String, Failure>) -> Void) {
      let request = SFSpeechURLRecognitionRequest(url: url)
      request.requiresOnDeviceRecognition = true
      request.shouldReportPartialResults = false
      if #available(iOS 16, macOS 13, *) {
        request.addsPunctuation = true
      }
      recognizer.queue = .main
      task = recognizer.recognitionTask(with: request) { [self] result, error in
        guard !finished else { return }
        if let result, result.isFinal {
          finished = true
          done(.success(result.bestTranscription.formattedString))
        } else if let error {
          finished = true
          let nsError = error as NSError
          // The recognizer ends a file that holds no speech with "No speech
          // detected" (kAFAssistantErrorDomain 1110).
          if nsError.domain == "kAFAssistantErrorDomain" && nsError.code == 1110 {
            done(.success(""))
          } else if nsError.domain == "kLSRErrorDomain" && nsError.code == 300 {
            // "Failed to initialize recognizer": the on-device speech model
            // is not installed although the recognizer claims on-device
            // support (seen on the iOS 27 simulator, whose
            // com.apple.speech.automaticspeechrecognition assets are absent).
            done(.failure(.unavailable(language: recognizer.locale.identifier)))
          } else {
            done(.failure(.failed("\(nsError.domain) \(nsError.code): \(nsError.localizedDescription)")))
          }
        }
      }
    }
  }
}

#if canImport(Flutter) || canImport(FlutterMacOS)
/// Answers `transcribe` on the `chat.fluffy.fluffychat/transcription`
/// channel that lib/utils/voice_transcription/apple_speech.dart calls with
/// `{"path": <audio file>}`: the transcript, or an error whose code is
/// `denied`, `restricted`, `unavailable` (details: the language) or `failed`.
enum VoiceTranscriptionChannel {
  static func attach(to messenger: FlutterBinaryMessenger) {
    let channel = FlutterMethodChannel(
      name: "chat.fluffy.fluffychat/transcription",
      binaryMessenger: messenger
    )
    channel.setMethodCallHandler { call, result in
      guard call.method == "transcribe" else {
        result(FlutterMethodNotImplemented)
        return
      }
      guard let path = (call.arguments as? [String: Any])?["path"] as? String else {
        result(FlutterError(code: "failed", message: "No path", details: nil))
        return
      }
      OnDeviceSpeech.transcribe(URL(fileURLWithPath: path)) { outcome in
        switch outcome {
        case .success(let text):
          result(text)
        case .failure(.denied):
          result(FlutterError(code: "denied", message: nil, details: nil))
        case .failure(.restricted):
          result(FlutterError(code: "restricted", message: nil, details: nil))
        case .failure(.unavailable(let language)):
          result(FlutterError(code: "unavailable", message: nil, details: language))
        case .failure(.failed(let message)):
          result(FlutterError(code: "failed", message: message, details: nil))
        }
      }
    }
  }
}
#endif
