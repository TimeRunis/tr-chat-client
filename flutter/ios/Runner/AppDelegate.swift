import Flutter
import UIKit
import BackgroundTasks
import UserNotifications

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  private let refreshID = (Bundle.main.bundleIdentifier ?? "TRChat") + ".messages"
  private var worker: FlutterEngine?
  private var task: BGTask?

  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    UNUserNotificationCenter.current().delegate = self
    BGTaskScheduler.shared.register(forTaskWithIdentifier: refreshID, using: .main) {
      [weak self] task in
      self?.refresh(task)
    }
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)
    Self.connectBadge(engineBridge.applicationRegistrar.messenger())
    IncomingFiles.shared.connect(engineBridge.applicationRegistrar.messenger())
    let display = FlutterMethodChannel(name: "tr_chat/display",
                                       binaryMessenger: engineBridge.applicationRegistrar.messenger())
    display.setMethodCallHandler { call, result in
      guard call.method == "keepScreenOn", let enabled = call.arguments as? Bool else {
        result(FlutterMethodNotImplemented)
        return
      }
      UIApplication.shared.isIdleTimerDisabled = enabled
      result(nil)
    }
    let updates = FlutterMethodChannel(name: "tr_chat/updates",
                                      binaryMessenger: engineBridge.applicationRegistrar.messenger())
    updates.setMethodCallHandler { call, result in
      guard call.method == "installedVersion" else {
        result(FlutterMethodNotImplemented)
        return
      }
      result(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String)
    }
    let documents = FlutterMethodChannel(name: "tr_chat/documents",
                                        binaryMessenger: engineBridge.applicationRegistrar.messenger())
    documents.setMethodCallHandler { call, result in
      DispatchQueue.global(qos: .userInitiated).async {
        do {
          let value = try Self.readDocument(call)
          DispatchQueue.main.async { result(value) }
        } catch {
          DispatchQueue.main.async {
            result(FlutterError(code: "document", message: "Cannot read selected document", details: nil))
          }
        }
      }
    }
    let channel = FlutterMethodChannel(name: "tr_chat/refresh",
                                      binaryMessenger: engineBridge.applicationRegistrar.messenger())
    channel.setMethodCallHandler { [weak self] call, result in
      guard let self = self, call.method == "schedule" else {
        result(FlutterMethodNotImplemented)
        return
      }
      do {
        if call.arguments as? Bool == true {
          try self.schedule()
        } else {
          BGTaskScheduler.shared.cancel(taskRequestWithIdentifier: self.refreshID)
          self.finish(false)
        }
        result(nil)
      } catch {
        result(FlutterError(code: "refresh", message: "Background refresh unavailable", details: nil))
      }
    }
  }

  private static func connectBadge(_ messenger: FlutterBinaryMessenger) {
    let channel = FlutterMethodChannel(name: "tr_chat/badge", binaryMessenger: messenger)
    channel.setMethodCallHandler { call, result in
      guard call.method == "set", let count = call.arguments as? Int, count >= 0 else {
        result(FlutterMethodNotImplemented)
        return
      }
      if #available(iOS 16.0, *) {
        UNUserNotificationCenter.current().setBadgeCount(count) { error in
          DispatchQueue.main.async {
            if let error = error {
              result(FlutterError(code: "badge", message: error.localizedDescription, details: nil))
            } else {
              result(nil)
            }
          }
        }
      } else {
        UIApplication.shared.applicationIconBadgeNumber = count
        result(nil)
      }
    }
  }

  private static func readDocument(_ call: FlutterMethodCall) throws -> Any? {
    let args = call.arguments as? [String]
    guard let token = (call.arguments as? String) ?? args?.first,
          let data = Data(base64Encoded: token) else { throw CocoaError(.fileReadCorruptFile) }
    var stale = false
    let folder = try URL(resolvingBookmarkData: data, bookmarkDataIsStale: &stale)
    guard folder.startAccessingSecurityScopedResource() else { throw CocoaError(.fileReadNoPermission) }
    defer { folder.stopAccessingSecurityScopedResource() }
    let files = FileManager.default
    if call.method == "list" {
      let keys: Set<URLResourceKey> = [.isRegularFileKey, .fileSizeKey]
      let children = try files.contentsOfDirectory(at: folder, includingPropertiesForKeys: Array(keys),
                                                   options: [.skipsHiddenFiles])
      return children.compactMap { url -> [Any?]? in
        guard let info = try? url.resourceValues(forKeys: keys), info.isRegularFile == true else { return nil }
        return [url.lastPathComponent, url.lastPathComponent, info.fileSize]
      }
    }
    guard call.method == "copy", let args = args, args.count == 3,
          !args[1].contains("/"), args[1] != "..", args[1] != "." else { throw CocoaError(.fileReadInvalidFileName) }
    let source = folder.appendingPathComponent(args[1])
    guard try source.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true else {
      throw CocoaError(.fileReadNoPermission)
    }
    try files.copyItem(at: source, to: URL(fileURLWithPath: args[2]))
    return nil
  }

  private func schedule() throws {
    let request = BGAppRefreshTaskRequest(identifier: refreshID)
    request.earliestBeginDate = Date(timeIntervalSinceNow: 15 * 60)
    try BGTaskScheduler.shared.submit(request)
  }

  private func refresh(_ task: BGTask) {
    try? schedule()
    guard UIApplication.shared.applicationState == .background, worker == nil else {
      task.setTaskCompleted(success: true)
      return
    }
    self.task = task
    task.expirationHandler = { [weak self] in
      DispatchQueue.main.async { self?.finish(false) }
    }
    let engine = FlutterEngine(name: "tr-chat-refresh", project: nil, allowHeadlessExecution: true)
    worker = engine
    guard engine.run(withEntrypoint: "backgroundRefresh") else {
      finish(false)
      return
    }
    GeneratedPluginRegistrant.register(with: engine)
    Self.connectBadge(engine.binaryMessenger)
    let channel = FlutterMethodChannel(name: "tr_chat/refresh", binaryMessenger: engine.binaryMessenger)
    channel.setMethodCallHandler { [weak self] call, result in
      guard call.method == "finish" else {
        result(FlutterMethodNotImplemented)
        return
      }
      result(nil)
      DispatchQueue.main.async { self?.finish(call.arguments as? Bool == true) }
    }
  }

  private func finish(_ success: Bool) {
    guard let task = task else { return }
    self.task = nil
    worker?.destroyContext()
    worker = nil
    task.setTaskCompleted(success: success)
  }
}
