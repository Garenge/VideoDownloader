import Foundation
import XCTest
@testable import Runner

final class DiskTransferTests: XCTestCase {
  private var root: URL!
  private var source: URL!
  private var directory: URL!
  private var target: URL!

  override func setUpWithError() throws {
    root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    directory = root.appendingPathComponent("disk")
    source = root.appendingPathComponent("video.mp4")
    target = directory.appendingPathComponent("video.mp4")
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    try Data(repeating: 7, count: 2 * 1024 * 1024).write(to: source)
    try Data([9]).write(to: target)
  }

  override func tearDownWithError() throws {
    try FileManager.default.removeItem(at: root)
  }

  func testOverwritesOnlyTheOriginalNameAfterVerification() throws {
    let first = try performCopy()
    XCTAssertEqual(first, target)
    XCTAssertEqual(try Data(contentsOf: target), try Data(contentsOf: source))
    try Data([3, 4]).write(to: source)
    let second = try performCopy()
    XCTAssertEqual(second, target)
    XCTAssertEqual(try Data(contentsOf: target), Data([3, 4]))
    XCTAssertEqual(try targetNames(), ["video.mp4"])
    XCTAssertTrue(FileManager.default.fileExists(atPath: source.path))
  }

  func testCancellationPreservesThePreviousFileAndRemovesPartialFile() throws {
    let cancellation = DiskTransferCancellation()
    XCTAssertThrowsError(try DiskTransferFile.copy(
      source: source, directory: directory, cancellation: cancellation,
      onWrite: { _, _ in cancellation.cancel() }, onVerify: { _ in }
    ))
    XCTAssertEqual(try Data(contentsOf: target), Data([9]))
    XCTAssertEqual(try targetNames(), ["video.mp4"])
    XCTAssertTrue(FileManager.default.fileExists(atPath: source.path))
  }

  func testChecksumFailureDoesNotOverwriteThePreviousFile() throws {
    var tampered = false
    XCTAssertThrowsError(try DiskTransferFile.copy(
      source: source, directory: directory, cancellation: DiskTransferCancellation(),
      onWrite: { _, _ in
        if !tampered {
          tampered = true
          do {
            try self.corruptPartialFile()
          } catch {
            XCTFail("Unable to corrupt fixture: \(error)")
          }
        }
      }, onVerify: { _ in }
    ))
    XCTAssertTrue(tampered)
    XCTAssertEqual(try Data(contentsOf: target), Data([9]))
    XCTAssertEqual(try targetNames(), ["video.mp4"])
  }

  func testSourceDirectoryCannotBeUsedAsTheOverwriteTarget() throws {
    XCTAssertThrowsError(try DiskTransferFile.copy(
      source: source, directory: root, cancellation: DiskTransferCancellation(),
      onWrite: { _, _ in }, onVerify: { _ in }
    ))
    XCTAssertEqual(try Data(contentsOf: source).count, 2 * 1024 * 1024)
  }

  func testDuplicateSourceNamesAreRejectedBeforeAnyWrite() throws {
    let otherDirectory = root.appendingPathComponent("other")
    try FileManager.default.createDirectory(at: otherDirectory, withIntermediateDirectories: true)
    let other = otherDirectory.appendingPathComponent("video.mp4")
    try Data([8]).write(to: other)
    let result = DiskTransferBatch(sources: [source, other]) { _ in }.run(directory: directory)
    XCTAssertEqual(result["status"] as? String, "failed")
    XCTAssertTrue((result["files"] as? [[String: Any]])?.isEmpty ?? false)
    XCTAssertEqual(try Data(contentsOf: target), Data([9]))
  }

  func testFailedRenamePreservesAnExistingDirectory() throws {
    try FileManager.default.removeItem(at: target)
    try FileManager.default.createDirectory(at: target, withIntermediateDirectories: true)
    let marker = target.appendingPathComponent("keep.txt")
    try Data([9]).write(to: marker)
    XCTAssertThrowsError(try performCopy())
    XCTAssertEqual(try Data(contentsOf: marker), Data([9]))
    XCTAssertEqual(try targetNames(), ["video.mp4"])
  }

  private func performCopy() throws -> URL {
    try DiskTransferFile.copy(
      source: source, directory: directory, cancellation: DiskTransferCancellation(),
      onWrite: { _, _ in }, onVerify: { _ in }
    )
  }

  private func targetNames() throws -> [String] {
    try FileManager.default.contentsOfDirectory(atPath: directory.path).sorted()
  }

  private func corruptPartialFile() throws {
    let files = try FileManager.default.contentsOfDirectory(
      at: directory, includingPropertiesForKeys: nil
    )
    let partial = try XCTUnwrap(files.first { $0.pathExtension == "part" })
    let handle = try FileHandle(forWritingTo: partial)
    defer { try? handle.close() }
    try handle.write(contentsOf: Data([1]))
  }
}
