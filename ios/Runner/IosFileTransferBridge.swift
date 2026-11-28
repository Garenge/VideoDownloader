import Flutter
import UIKit
import UniformTypeIdentifiers

final class IosFileTransferBridge: NSObject, UIDocumentPickerDelegate {
  private var channel: FlutterMethodChannel?
  private var selectionResult: FlutterResult?
  private var directory: URL?
  private var scoped = false
  private var batch: DiskTransferBatch?

  func register(messenger: FlutterBinaryMessenger) {
    let channel = FlutterMethodChannel(
      name: "videodownloader/file_transfer", binaryMessenger: messenger
    )
    self.channel = channel
    channel.setMethodCallHandler { [weak self] call, result in
      guard let self else { return }
      switch call.method {
      case "selectDirectory": self.selectDirectory(result)
      case "start": self.start(call.arguments, result: result)
      case "cancel":
        self.batch?.cancellation.cancel()
        result(nil)
      case "release":
        if self.batch == nil { self.releaseDirectory() }
        result(nil)
      default: result(FlutterMethodNotImplemented)
      }
    }
  }

  private func selectDirectory(_ result: @escaping FlutterResult) {
    guard batch == nil, selectionResult == nil, let presenter = presenter() else {
      result(FlutterError(code: "busy", message: "请等待当前操作完成", details: nil))
      return
    }
    selectionResult = result
    let picker = UIDocumentPickerViewController(forOpeningContentTypes: [.folder], asCopy: false)
    picker.delegate = self
    picker.allowsMultipleSelection = false
    presenter.present(picker, animated: true)
  }

  func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
    let callback = selectionResult
    selectionResult = nil
    callback?(nil)
  }

  func documentPicker(
    _ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]
  ) {
    releaseDirectory()
    directory = urls.first
    scoped = directory?.startAccessingSecurityScopedResource() ?? false
    let callback = selectionResult
    selectionResult = nil
    callback?(directory?.path)
  }

  private func start(_ arguments: Any?, result: @escaping FlutterResult) {
    let args = arguments as? [String: Any]
    guard batch == nil, selectionResult == nil, let directory,
          let paths = args?["paths"] as? [String], !paths.isEmpty else {
      result(FlutterError(code: "unavailable", message: "请先选择目标目录", details: nil))
      return
    }
    let sources = paths.compactMap { IosMediaBridge.documentURL($0) }
    guard sources.count == paths.count, Set(sources.map(\.path)).count == paths.count else {
      result(FlutterError(code: "invalid_files", message: "源文件必须在 App 下载目录中", details: nil))
      return
    }
    let originalPaths = Dictionary(uniqueKeysWithValues: zip(sources.map(\.path), paths))
    let operation = DiskTransferBatch(sources: sources) { payload in
      DispatchQueue.main.async { self.channel?.invokeMethod("progress", arguments: payload) }
    }
    batch = operation
    let previousIdle = UIApplication.shared.isIdleTimerDisabled
    UIApplication.shared.isIdleTimerDisabled = true
    // 目录权限维持到页面关闭；传输、同步和读回校验全部在后台队列执行。
    DispatchQueue.global(qos: .userInitiated).async {
      var response: [String: Any]?
      var error: NSError?
      NSFileCoordinator().coordinate(writingItemAt: directory, options: [], error: &error) {
        response = operation.run(directory: $0)
      }
      DispatchQueue.main.async {
        UIApplication.shared.isIdleTimerDisabled = previousIdle
        self.batch = nil
        if var response {
          // iOS 的 /var 路径可能解析成 /private/var，回执保留 Flutter 原始路径用于精确匹配。
          let files = response["files"] as? [[String: Any]] ?? []
          response["files"] = files.map { entry -> [String: Any] in
            var receipt = entry
            if let path = entry["sourcePath"] as? String {
              receipt["sourcePath"] = originalPaths[path] ?? path
            }
            return receipt
          }
          result(response)
        } else {
          result(FlutterError(
            code: "transfer_failed", message: error?.localizedDescription ?? "无法写入目录", details: nil
          ))
        }
      }
    }
  }

  private func releaseDirectory() {
    if scoped { directory?.stopAccessingSecurityScopedResource() }
    scoped = false
    directory = nil
  }

  private func presenter() -> UIViewController? {
    let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
    var controller = scenes.filter { $0.activationState == .foregroundActive }
      .flatMap(\.windows).first(where: \.isKeyWindow)?.rootViewController
    while let presented = controller?.presentedViewController { controller = presented }
    return controller
  }
}
