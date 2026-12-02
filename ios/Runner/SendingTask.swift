import BackgroundTasks
import Flutter
import UIKit

/// Keeps the app running while attachments send, for
/// lib/utils/send_keep_alive.dart: answers `show` (`title`, `files`, `done`)
/// and `hide` on the `chat.fluffy.fluffychat/sending` channel.
///
/// iOS suspends an app seconds after it leaves the screen, which would stop
/// an upload that runs in Dart. Two things hold it:
///
/// - A UIKit background task, on every iOS version. It buys about half a
///   minute, enough for photos and short clips.
/// - A continued processing task (iOS 26 and later), which the system shows
///   with the title and a progress bar and lets run until the work is done
///   or the user stops it. Its identifier has to be listed in Info.plist
///   under `BGTaskSchedulerPermittedIdentifiers`, and its handler has to be
///   registered before the app finishes launching (`register`).
///
/// Both end at `hide`, when the last send is through.
final class SendingTask {
  static let shared = SendingTask()

  private static let identifier = "\(Bundle.main.bundleIdentifier ?? "").sending"

  private var uiTask: UIBackgroundTaskIdentifier = .invalid
  // A BGContinuedProcessingTask once the system has started one; typed
  // loosely because the class exists from iOS 26 only.
  private var continuedTask: AnyObject?
  // Whether a continued processing task was asked for and has not ended.
  private var requested = false
  // Whether the system turned the request down for the sends in flight,
  // so their progress updates do not ask again.
  private var refused = false
  private var title = ""
  private var files = 0
  private var done = 0

  /// Registers the handler the system calls when it starts the continued
  /// processing task. Call from `application(_:didFinishLaunchingWithOptions:)`.
  func register() {
    guard #available(iOS 26.0, *) else { return }
    BGTaskScheduler.shared.register(
      forTaskWithIdentifier: SendingTask.identifier, using: .main
    ) { [weak self] task in
      guard let self, let task = task as? BGContinuedProcessingTask else {
        task.setTaskCompleted(success: false)
        return
      }
      // The sends may have finished while the request waited.
      guard self.requested else {
        task.setTaskCompleted(success: true)
        return
      }
      self.continuedTask = task
      task.expirationHandler = { [weak self] in
        // The user stopped it or the system needs the time back; the UIKit
        // task, if it still runs, is all that holds the app from here.
        task.setTaskCompleted(success: false)
        self?.continuedTask = nil
        self?.requested = false
      }
      self.report()
    }
  }

  func attach(to messenger: FlutterBinaryMessenger) {
    let channel = FlutterMethodChannel(
      name: "chat.fluffy.fluffychat/sending",
      binaryMessenger: messenger
    )
    channel.setMethodCallHandler { [weak self] call, result in
      switch call.method {
      case "show":
        let arguments = call.arguments as? [String: Any]
        result(
          self?.show(
            title: arguments?["title"] as? String ?? "",
            files: arguments?["files"] as? Int ?? 0,
            done: arguments?["done"] as? Int ?? 0
          ) ?? false)
      case "hide":
        self?.hide()
        result(nil)
      default:
        result(FlutterMethodNotImplemented)
      }
    }
  }

  /// Holds the app for sends of `files` files, `done` of them through.
  /// Returns whether anything holds it.
  private func show(title: String, files: Int, done: Int) -> Bool {
    self.title = title
    self.files = files
    self.done = done
    if uiTask == .invalid {
      uiTask = UIApplication.shared.beginBackgroundTask(withName: "Sending") { [weak self] in
        self?.endUITask()
      }
    }
    if #available(iOS 26.0, *) {
      if continuedTask != nil {
        report()
      } else if !requested && !refused {
        let request = BGContinuedProcessingTaskRequest(
          identifier: SendingTask.identifier, title: title, subtitle: progressText)
        // Sends start now or not at all, so a request the system cannot
        // start at once is not queued behind another.
        request.strategy = .fail
        do {
          try BGTaskScheduler.shared.submit(request)
          requested = true
        } catch {
          refused = true
          NSLog("Seam: no continued processing task for the send: \(error)")
        }
      }
    }
    return uiTask != .invalid || requested
  }

  private func hide() {
    if #available(iOS 26.0, *) {
      if let task = continuedTask as? BGContinuedProcessingTask {
        task.progress.completedUnitCount = task.progress.totalUnitCount
        task.setTaskCompleted(success: true)
      } else if requested {
        BGTaskScheduler.shared.cancel(taskRequestWithIdentifier: SendingTask.identifier)
      }
    }
    continuedTask = nil
    requested = false
    refused = false
    endUITask()
  }

  private func endUITask() {
    guard uiTask != .invalid else { return }
    UIApplication.shared.endBackgroundTask(uiTask)
    uiTask = .invalid
  }

  /// "2/5": how many files are through, under the title the system shows.
  private var progressText: String { "\(done)/\(files)" }

  @available(iOS 26.0, *)
  private func report() {
    guard let task = continuedTask as? BGContinuedProcessingTask else { return }
    task.progress.totalUnitCount = Int64(max(files, 1))
    task.progress.completedUnitCount = Int64(min(done, files))
    task.updateTitle(title, subtitle: progressText)
  }
}
