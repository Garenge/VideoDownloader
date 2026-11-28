import Flutter
import UIKit
import UniformTypeIdentifiers

final class IosDiskTransferBridge: NSObject, UIDocumentPickerDelegate {
  private var pending: FlutterResult?
  private var sizeMB = 10

  func register(messenger: FlutterBinaryMessenger) {
    let channel = FlutterMethodChannel(
      name: "videodownloader/disk_transfer_test", binaryMessenger: messenger
    )
    channel.setMethodCallHandler { [weak self] call, result in
      guard call.method == "run" else {
        result(FlutterMethodNotImplemented)
        return
      }
      self?.selectDirectory(arguments: call.arguments, result: result)
    }
  }

  private func selectDirectory(arguments: Any?, result: @escaping FlutterResult) {
    guard pending == nil else {
      result(FlutterError(code: "busy", message: "已有测试正在进行", details: nil))
      return
    }
    let args = arguments as? [String: Any] ?? [:]
    sizeMB = min(max(args["sizeMB"] as? Int ?? 10, 1), 1024)
    guard let presenter = presenter() else {
      result(FlutterError(code: "unavailable", message: "无法打开目录选择器", details: nil))
      return
    }
    pending = result
    let picker = UIDocumentPickerViewController(forOpeningContentTypes: [.folder], asCopy: false)
    picker.delegate = self
    picker.allowsMultipleSelection = false
    presenter.present(picker, animated: true)
  }

  func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
    finish(nil)
  }

  func documentPicker(
    _ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]
  ) {
    guard let directory = urls.first else {
      finish(nil)
      return
    }
    let size = sizeMB
    let previousIdleTimer = UIApplication.shared.isIdleTimerDisabled
    UIApplication.shared.isIdleTimerDisabled = true
    // 仅在本次测试内保留外部目录权限，文件 IO 避免阻塞主线程。
    DispatchQueue.global(qos: .userInitiated).async {
      let accessing = directory.startAccessingSecurityScopedResource()
      defer { if accessing { directory.stopAccessingSecurityScopedResource() } }
      let response: Any
      do {
        var coordinatedError: NSError?
        var operation: Result<[String: Any], Error>?
        NSFileCoordinator().coordinate(
          writingItemAt: directory, options: [], error: &coordinatedError
        ) { coordinatedURL in
          operation = Result {
            try DiskTransferProbe.run(directory: coordinatedURL, sizeMB: size)
          }
        }
        if let error = coordinatedError { throw error }
        guard let operation else {
          throw NSError(domain: "DiskTransferProbe", code: 2, userInfo: [
            NSLocalizedDescriptionKey: "无法获得目录写入权限",
          ])
        }
        response = try operation.get()
      } catch {
        print("IosDiskTransferBridge.swift#documentPicker: 测试失败 error=\(error)")
        response = FlutterError(code: "transfer_failed", message: error.localizedDescription, details: nil)
      }
      DispatchQueue.main.async {
        UIApplication.shared.isIdleTimerDisabled = previousIdleTimer
        self.finish(response)
      }
    }
  }

  private func finish(_ response: Any?) {
    let callback = pending
    pending = nil
    callback?(response)
  }

  private func presenter() -> UIViewController? {
    let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
    var controller = scenes.filter { $0.activationState == .foregroundActive }
      .flatMap(\.windows).first(where: \.isKeyWindow)?.rootViewController
    while let presented = controller?.presentedViewController { controller = presented }
    return controller
  }
}
