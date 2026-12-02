import Cocoa
import UniformTypeIdentifiers

/// Takes whatever another app shares to Seam from the Share menu and hands
/// it to the app.
///
/// Every attachment is one of three things: a web link, a piece of text, or
/// data. Data of any kind (a file from Finder, a photo from Photos, a PDF
/// from Preview) is copied as a file into a folder of its own under the app
/// group's `SharedItems` folder, so nothing is decoded here. The list goes
/// next to the files as `Share.json`, in the form the receive_sharing_intent
/// plugin's `SharedMediaFile` takes in Dart, and the app is opened with a
/// `ShareMedia-<app's bundle id>:share` link. The app takes the list from
/// there (`ShareIntake` in Runner/ShareIntake.swift).
class ShareViewController: NSViewController {
  /// The app this extension is embedded in: Seam.app/Contents/PlugIns/
  /// <this>.appex, three folders up.
  private var appURL: URL {
    Bundle.main.bundleURL
      .deletingLastPathComponent()
      .deletingLastPathComponent()
      .deletingLastPathComponent()
  }

  private var appBundleId: String {
    Bundle(url: appURL)?.bundleIdentifier ?? "dev.threeonetwo.seam"
  }

  private var appGroupId: String? {
    Bundle.main.object(forInfoDictionaryKey: "AppGroupId") as? String
  }

  override func loadView() {
    let spinner = NSProgressIndicator()
    spinner.style = .spinning
    spinner.controlSize = .regular
    spinner.translatesAutoresizingMaskIntoConstraints = false
    spinner.startAnimation(nil)
    let view = NSView(frame: NSRect(x: 0, y: 0, width: 120, height: 80))
    view.addSubview(spinner)
    NSLayoutConstraint.activate([
      spinner.centerXAnchor.constraint(equalTo: view.centerXAnchor),
      spinner.centerYAnchor.constraint(equalTo: view.centerYAnchor),
    ])
    self.view = view
  }

  override func viewDidAppear() {
    super.viewDidAppear()
    let providers = (extensionContext?.inputItems ?? [])
      .compactMap { $0 as? NSExtensionItem }
      .flatMap { $0.attachments ?? [] }
    guard !providers.isEmpty, let folder = makeFolder() else {
      finish(with: [], in: nil)
      return
    }

    // One slot per attachment, so the app gets them in the order they were
    // shared however the loads finish.
    var slots = [[String: String]?](repeating: nil, count: providers.count)
    let lock = NSLock()
    let group = DispatchGroup()
    for (index, provider) in providers.enumerated() {
      group.enter()
      load(provider, index: index, into: folder) { file in
        lock.lock()
        slots[index] = file
        lock.unlock()
        group.leave()
      }
    }
    group.notify(queue: .main) { [weak self] in
      self?.finish(with: slots.compactMap { $0 }, in: folder)
    }
  }

  /// A folder of its own for this share, so two items with the same name do
  /// not overwrite one another across shares. Its name starts with the time
  /// in milliseconds, so the app can take shares in the order they came.
  private func makeFolder() -> URL? {
    guard
      let id = appGroupId,
      let container = FileManager.default.containerURL(
        forSecurityApplicationGroupIdentifier: id)
    else { return nil }
    let millis = Int64(Date().timeIntervalSince1970 * 1000)
    let folder =
      container
      .appendingPathComponent("SharedItems", isDirectory: true)
      .appendingPathComponent("\(millis)-\(UUID().uuidString)", isDirectory: true)
    do {
      try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
      return folder
    } catch {
      NSLog("Seam Share: unable to make %@: %@", folder.path, "\(error)")
      return nil
    }
  }

  private func load(
    _ provider: NSItemProvider, index: Int, into folder: URL,
    done: @escaping ([String: String]?) -> Void
  ) {
    let identifiers = provider.registeredTypeIdentifiers
    let types = identifiers.compactMap { UTType($0) }

    // A file, as Finder shares one: its address, copied from where it is.
    if types.contains(where: { $0.conforms(to: .fileURL) }) {
      _ = provider.loadObject(ofClass: URL.self) { url, _ in
        guard let url = url, url.isFileURL else {
          done(nil)
          return
        }
        done(Self.copy(url, suggested: nil, index: index, into: folder))
      }
      return
    }

    // A web link.
    if types.contains(where: { $0.conforms(to: .url) }) {
      _ = provider.loadObject(ofClass: URL.self) { url, _ in
        done(url.map { ["path": $0.absoluteString, "type": "url"] })
      }
      return
    }

    // Text typed or selected in the other app, which has no file behind it.
    let textOnly = !types.isEmpty && types.allSatisfy { $0.conforms(to: .text) }
    if textOnly, provider.canLoadObject(ofClass: String.self) {
      _ = provider.loadObject(ofClass: String.self) { text, _ in
        done(text.map { ["path": $0, "mimeType": "text/plain", "type": "text"] })
      }
      return
    }

    // Everything else is data: the most specific type the item offers.
    guard
      let identifier = identifiers.first(where: { id in
        UTType(id)?.conforms(to: .data) == true
      }) ?? identifiers.first
    else {
      done(nil)
      return
    }
    provider.loadFileRepresentation(forTypeIdentifier: identifier) { source, _ in
      // `source` is deleted when this block returns, so the copy is made here.
      guard let source = source else {
        done(nil)
        return
      }
      done(
        Self.copy(
          source, suggested: provider.suggestedName, type: UTType(identifier),
          index: index, into: folder))
    }
  }

  /// Copies the file at `source` into `folder` and describes the copy for
  /// the app, or returns nil for a folder or a file that cannot be read.
  private static func copy(
    _ source: URL, suggested: String?, type: UTType? = nil, index: Int, into folder: URL
  ) -> [String: String]? {
    let values = try? source.resourceValues(forKeys: [.isDirectoryKey, .contentTypeKey])
    if values?.isDirectory == true { return nil }
    let type = type ?? values?.contentType ?? UTType(filenameExtension: source.pathExtension)
    let name = fileName(suggested: suggested, source: source, type: type, index: index)
    let destination = folder.appendingPathComponent(name)
    do {
      try FileManager.default.copyItem(at: source, to: destination)
    } catch {
      NSLog("Seam Share: unable to copy %@: %@", source.path, "\(error)")
      return nil
    }
    let kind: String
    if type?.conforms(to: .image) == true {
      kind = "image"
    } else if type?.conforms(to: .movie) == true {
      kind = "video"
    } else {
      kind = "file"
    }
    var file = ["path": destination.path, "type": kind]
    file["mimeType"] = type?.preferredMIMEType
    return file
  }

  /// The name the other app suggests, with the type's extension if it has
  /// none; else the file's own name. The index keeps two items of one share
  /// apart.
  static func fileName(suggested: String?, source: URL, type: UTType?, index: Int) -> String {
    var name = suggested?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    name = name.replacingOccurrences(of: "/", with: "-")
    if name.isEmpty { name = source.lastPathComponent }
    if (name as NSString).pathExtension.isEmpty {
      let ext = source.pathExtension.isEmpty ? type?.preferredFilenameExtension : source.pathExtension
      if let ext = ext, !ext.isEmpty { name += ".\(ext)" }
    }
    return index == 0 ? name : "\(index + 1)-\(name)"
  }

  /// Writes the list beside the files, opens the app on it, and closes the
  /// share. Nothing usable cancels the share instead, and its folder goes.
  private func finish(with files: [[String: String]], in folder: URL?) {
    guard
      let folder = folder, !files.isEmpty,
      let data = try? JSONSerialization.data(withJSONObject: files),
      (try? data.write(to: folder.appendingPathComponent("Share.json"))) != nil,
      let link = URL(string: "ShareMedia-\(appBundleId):share")
    else {
      if let folder = folder { try? FileManager.default.removeItem(at: folder) }
      extensionContext?.cancelRequest(
        withError: NSError(domain: "dev.threeonetwo.seam.share", code: 1))
      return
    }
    // Opened with this very app, not whichever copy of Seam Launch Services
    // would pick for the link.
    NSWorkspace.shared.open(
      [link], withApplicationAt: appURL, configuration: NSWorkspace.OpenConfiguration()
    ) { [weak self] _, error in
      if let error = error {
        NSLog("Seam Share: unable to open %@: %@", link.absoluteString, "\(error)")
      }
      DispatchQueue.main.async {
        self?.extensionContext?.completeRequest(returningItems: [], completionHandler: nil)
      }
    }
  }
}
