import Flutter
import UIKit

class SceneDelegate: FlutterSceneDelegate {
  override func scene(_ scene: UIScene, willConnectTo session: UISceneSession,
                      options connectionOptions: UIScene.ConnectionOptions) {
    super.scene(scene, willConnectTo: session, options: connectionOptions)
    IncomingFiles.shared.receive(connectionOptions.urlContexts)
  }

  override func scene(_ scene: UIScene, openURLContexts contexts: Set<UIOpenURLContext>) {
    IncomingFiles.shared.receive(contexts)
    let others = contexts.filter { !$0.url.isFileURL }
    if !others.isEmpty { super.scene(scene, openURLContexts: others) }
  }
}

final class IncomingFiles {
  static let shared = IncomingFiles()
  private let worker = DispatchQueue(label: "tr_chat.incoming", qos: .userInitiated)
  private var pending: [[String]] = []
  private var channel: FlutterMethodChannel?
  private var ready = false

  func connect(_ messenger: FlutterBinaryMessenger) {
    let channel = FlutterMethodChannel(name: "tr_chat/incoming", binaryMessenger: messenger)
    self.channel = channel
    ready = false
    channel.setMethodCallHandler { [weak self] call, result in
      guard let self = self, call.method == "ready" else {
        result(FlutterMethodNotImplemented)
        return
      }
      self.ready = true
      result(self.pending)
      self.pending.removeAll()
    }
  }

  func receive(_ contexts: Set<UIOpenURLContext>) {
    let urls = contexts.map { $0.url }.filter { $0.isFileURL }
    guard !urls.isEmpty else { return }
    worker.async {
      var copies: [URL] = []
      do {
        for url in urls { copies.append(try self.stage(url)) }
      } catch {
        for copy in copies { try? FileManager.default.removeItem(at: copy.deletingLastPathComponent()) }
        copies.removeAll()
      }
      let paths = copies.map { $0.path }
      DispatchQueue.main.async {
        if self.ready { self.channel?.invokeMethod("files", arguments: paths) }
        else { self.pending.append(paths) }
      }
    }
  }

  private func stage(_ source: URL) throws -> URL {
    let files = FileManager.default
    let scoped = source.startAccessingSecurityScopedResource()
    defer { if scoped { source.stopAccessingSecurityScopedResource() } }
    let cache = try files.url(for: .cachesDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
    let dir = cache.appendingPathComponent("tr-picked-" + UUID().uuidString, isDirectory: true)
    try files.createDirectory(at: dir, withIntermediateDirectories: false)
    let target = dir.appendingPathComponent(source.lastPathComponent)
    var coordinationError: NSError?
    var copyError: Error?
    NSFileCoordinator().coordinate(readingItemAt: source, options: [], error: &coordinationError) { url in
      do {
        let info = try url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
        guard info.isRegularFile == true, info.isSymbolicLink != true else {
          throw CocoaError(.fileReadUnsupportedScheme)
        }
        try files.copyItem(at: url, to: target)
      } catch { copyError = error }
    }
    if let failure = copyError ?? coordinationError {
      try? files.removeItem(at: dir)
      throw failure
    }
    return target
  }
}
