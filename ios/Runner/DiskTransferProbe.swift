import Foundation
import CryptoKit
import Security

enum DiskTransferProbe {
  static func run(directory: URL, sizeMB: Int) throws -> [String: Any] {
    let manager = FileManager.default
    let target = directory.resolvingSymlinksInPath().standardizedFileURL
    var isDirectory: ObjCBool = false
    guard manager.fileExists(atPath: target.path, isDirectory: &isDirectory),
          isDirectory.boolValue else {
      throw failure("目标文件夹不存在")
    }
    let name = "disk_test_\(UUID().uuidString).bin"
    let source = manager.temporaryDirectory.appendingPathComponent(name)
    let output = target.appendingPathComponent(name)
    defer { try? manager.removeItem(at: source) }
    let expectedHash = try prepare(source: source, sizeMB: sizeMB)
    do {
      let seconds = try copy(source: source, output: output)
      // 读回校验放在计时区间之外，测速只包含复制和 synchronize。
      guard try digest(output) == expectedHash else { throw failure("写入后读回校验失败") }
      return [
        "path": output.path, "bytes": sizeMB * 1024 * 1024,
        "seconds": seconds, "verified": true,
      ]
    } catch {
      try? manager.removeItem(at: output)
      throw error
    }
  }

  private static func prepare(source: URL, sizeMB: Int) throws -> SHA256.Digest {
    var chunk = Data(count: 1024 * 1024)
    let status = chunk.withUnsafeMutableBytes {
      SecRandomCopyBytes(kSecRandomDefault, $0.count, $0.baseAddress!)
    }
    guard status == errSecSuccess else { throw failure("无法生成测试数据") }
    guard FileManager.default.createFile(atPath: source.path, contents: nil) else {
      throw failure("无法创建临时测试文件")
    }
    let handle = try FileHandle(forWritingTo: source)
    defer { try? handle.close() }
    var hash = SHA256()
    for _ in 0..<sizeMB {
      try autoreleasepool {
        try handle.write(contentsOf: chunk)
        hash.update(data: chunk)
      }
    }
    try handle.synchronize()
    return hash.finalize()
  }

  private static func copy(source: URL, output: URL) throws -> Double {
    let input = try FileHandle(forReadingFrom: source)
    defer { try? input.close() }
    let start = ProcessInfo.processInfo.systemUptime
    guard FileManager.default.createFile(atPath: output.path, contents: nil) else {
      throw failure("无法在目标目录创建文件，请检查供电、空间和写入权限")
    }
    let handle = try FileHandle(forWritingTo: output)
    defer { try? handle.close() }
    while try autoreleasepool(invoking: { () throws -> Bool in
      guard let data = try input.read(upToCount: 1024 * 1024), !data.isEmpty else { return false }
      try handle.write(contentsOf: data)
      return true
    }) {}
    try handle.synchronize()
    try handle.close()
    return max(ProcessInfo.processInfo.systemUptime - start, 0.000001)
  }

  private static func digest(_ url: URL) throws -> SHA256.Digest {
    let input = try FileHandle(forReadingFrom: url)
    defer { try? input.close() }
    var hash = SHA256()
    while try autoreleasepool(invoking: { () throws -> Bool in
      guard let data = try input.read(upToCount: 1024 * 1024), !data.isEmpty else { return false }
      hash.update(data: data)
      return true
    }) {}
    return hash.finalize()
  }

  private static func failure(_ message: String) -> NSError {
    NSError(domain: "DiskTransferProbe", code: 1, userInfo: [
      NSLocalizedDescriptionKey: message,
    ])
  }
}
