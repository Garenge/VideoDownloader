import Foundation

final class DiskTransferBatch {
  let cancellation = DiskTransferCancellation()
  private var lastEmission = 0.0
  private var copiedBytes = 0
  private var writeSeconds = 0.0
  private var completed: [[String: Any]] = []
  private let sources: [URL]
  private let emit: ([String: Any]) -> Void

  init(sources: [URL], emit: @escaping ([String: Any]) -> Void) {
    self.sources = sources
    self.emit = emit
  }

  func run(directory: URL) -> [String: Any] {
    var current = ""
    do {
      // 重名源文件会互相覆盖，无法同时保留整批副本，因此在写入前阻止这种选择。
      let names = sources.map { $0.lastPathComponent.precomposedStringWithCanonicalMapping.lowercased() }
      guard Set(names).count == names.count else {
        throw DiskTransferFile.failure("所选文件中包含同名文件，请分批传输")
      }
      let sizes = try sources.map { source -> Int in
        current = source.lastPathComponent
        let attributes = try FileManager.default.attributesOfItem(atPath: source.path)
        guard attributes[.type] as? FileAttributeType == .typeRegular,
              let size = attributes[.size] as? NSNumber else {
          throw DiskTransferFile.failure("源文件不是普通文件")
        }
        return size.intValue
      }
      let total = sizes.reduce(0, +)
      for (index, source) in sources.enumerated() {
        try cancellation.check()
        current = source.lastPathComponent
        var currentSeconds = 0.0
        let output = try autoreleasepool {
          try DiskTransferFile.copy(
            source: source, directory: directory, cancellation: cancellation,
            onWrite: { bytes, seconds in
              currentSeconds = seconds
              self.progress(
                phase: "copying", index: index, name: current, bytes: self.copiedBytes + bytes,
                total: total, seconds: self.writeSeconds + seconds, verified: 0
              )
            },
            onVerify: { verified in
              self.progress(
                phase: "verifying", index: index, name: current,
                bytes: self.copiedBytes + sizes[index], total: total,
                seconds: self.writeSeconds + currentSeconds, verified: verified
              )
            }
          )
        }
        copiedBytes += sizes[index]
        writeSeconds += currentSeconds
        completed.append(["sourcePath": source.path, "targetPath": output.path])
        progress(
          phase: "verified", index: index, name: output.lastPathComponent,
          bytes: copiedBytes, total: total, seconds: writeSeconds, verified: sizes[index], force: true
        )
      }
      return response(status: "completed", message: "全部文件已传输并通过校验")
    } catch is DiskTransferCancelled {
      return response(status: "cancelled", message: "传输已停止，源文件全部保留")
    } catch {
      print("DiskTransferBatch.swift#run: 文件传输失败 file=\(current) error=\(error)")
      return response(status: "failed", message: "\(current)：\(error.localizedDescription)")
    }
  }

  private func progress(
    phase: String, index: Int, name: String, bytes: Int, total: Int,
    seconds: Double, verified: Int, force: Bool = false
  ) {
    let now = ProcessInfo.processInfo.systemUptime
    guard force || now - lastEmission >= 0.15 else { return }
    lastEmission = now
    emit([
      "phase": phase, "index": index + 1, "count": sources.count,
      "name": name, "bytes": bytes, "total": total,
      "speed": Double(bytes) / max(seconds, 0.000001),
      "verifiedBytes": verified, "completed": completed.count,
    ])
  }

  private func response(status: String, message: String) -> [String: Any] {
    ["status": status, "message": message, "files": completed]
  }
}
