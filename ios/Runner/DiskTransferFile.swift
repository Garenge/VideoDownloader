import Foundation
import CryptoKit
import Darwin

struct DiskTransferCancelled: Error {}

final class DiskTransferCancellation {
  private let lock = NSLock()
  private var cancelled = false

  func cancel() {
    lock.lock()
    cancelled = true
    lock.unlock()
  }

  func check() throws {
    lock.lock()
    let value = cancelled
    lock.unlock()
    if value { throw DiskTransferCancelled() }
  }
}

enum DiskTransferFile {
  static func copy(
    source: URL, directory: URL, cancellation: DiskTransferCancellation,
    onWrite: (Int, Double) -> Void, onVerify: (Int) -> Void
  ) throws -> URL {
    let manager = FileManager.default
    let before = try manager.attributesOfItem(atPath: source.path)
    let target = directory.appendingPathComponent(source.lastPathComponent)
    try ensureDifferentFile(source: source, target: target, sourceAttributes: before)
    let temporary = directory.appendingPathComponent(".transfer_\(UUID().uuidString).part")
    defer { try? manager.removeItem(at: temporary) }
    // 先写独立临时文件，校验通过后才覆盖正式文件，失败或取消时保留旧文件。
    try Data().write(to: temporary, options: .withoutOverwriting)
    let expected = try write(
      source: source, output: temporary, cancellation: cancellation, progress: onWrite
    )
    guard try verify(temporary, cancellation: cancellation, progress: onVerify) == expected else {
      throw failure("目标文件读回校验失败")
    }
    let after = try manager.attributesOfItem(atPath: source.path)
    guard before[.size] as? NSNumber == after[.size] as? NSNumber,
          before[.modificationDate] as? Date == after[.modificationDate] as? Date,
          before[.systemFileNumber] as? NSNumber == after[.systemFileNumber] as? NSNumber else {
      throw failure("源文件在传输期间发生变化，请重新传输")
    }
    try cancellation.check()
    return try publish(temporary, target: target)
  }

  private static func write(
    source: URL, output: URL, cancellation: DiskTransferCancellation,
    progress: (Int, Double) -> Void
  ) throws -> SHA256.Digest {
    let input = try FileHandle(forReadingFrom: source)
    defer { try? input.close() }
    let handle = try FileHandle(forWritingTo: output)
    defer { try? handle.close() }
    var hash = SHA256()
    let start = ProcessInfo.processInfo.systemUptime
    var bytes = 0
    // FileHandle 的 Foundation 临时对象需要逐块释放，分块读取本身并不限制峰值内存。
    while try autoreleasepool(invoking: { () throws -> Bool in
      try cancellation.check()
      guard let data = try input.read(upToCount: 1024 * 1024), !data.isEmpty else { return false }
      try handle.write(contentsOf: data)
      hash.update(data: data)
      bytes += data.count
      progress(bytes, ProcessInfo.processInfo.systemUptime - start)
      return true
    }) {}
    try handle.synchronize()
    progress(bytes, ProcessInfo.processInfo.systemUptime - start)
    return hash.finalize()
  }

  private static func verify(
    _ url: URL, cancellation: DiskTransferCancellation, progress: (Int) -> Void
  ) throws -> SHA256.Digest {
    let handle = try FileHandle(forReadingFrom: url)
    defer { try? handle.close() }
    var hash = SHA256()
    var bytes = 0
    while try autoreleasepool(invoking: { () throws -> Bool in
      try cancellation.check()
      guard let data = try handle.read(upToCount: 1024 * 1024), !data.isEmpty else { return false }
      hash.update(data: data)
      bytes += data.count
      progress(bytes)
      return true
    }) {}
    return hash.finalize()
  }

  private static func publish(_ temporary: URL, target: URL) throws -> URL {
    // 临时文件与目标在同一目录，用 rename 直接替换，避免先删旧文件再移动留下空档。
    let errorCode = temporary.withUnsafeFileSystemRepresentation { sourcePath in
      target.withUnsafeFileSystemRepresentation { targetPath in
        Darwin.rename(sourcePath!, targetPath!) == 0 ? 0 : errno
      }
    }
    guard errorCode == 0 else {
      throw NSError(domain: NSPOSIXErrorDomain, code: Int(errorCode), userInfo: [
        NSFilePathErrorKey: target.path,
      ])
    }
    return target
  }

  private static func ensureDifferentFile(
    source: URL, target: URL, sourceAttributes: [FileAttributeKey: Any]
  ) throws {
    let samePath = source.resolvingSymlinksInPath().standardizedFileURL.path
      == target.resolvingSymlinksInPath().standardizedFileURL.path
    let targetAttributes = try? FileManager.default.attributesOfItem(atPath: target.path)
    var sameIdentity = false
    if let device = sourceAttributes[.systemNumber] as? NSNumber,
       let inode = sourceAttributes[.systemFileNumber] as? NSNumber,
       let targetDevice = targetAttributes?[.systemNumber] as? NSNumber,
       let targetInode = targetAttributes?[.systemFileNumber] as? NSNumber {
      sameIdentity = device == targetDevice && inode == targetInode
    }
    guard !samePath && !sameIdentity else {
      throw failure("目标文件与源文件相同，请选择硬盘上的其他目录")
    }
  }

  static func failure(_ message: String) -> NSError {
    NSError(domain: "DiskFileTransfer", code: 1, userInfo: [NSLocalizedDescriptionKey: message])
  }
}
