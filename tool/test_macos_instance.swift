import Foundation

/// Build alongside macos/Runner/MacInstance.swift with swiftc.
/// Uses private temporary directories. No application, library or MIDI device opens.
@main
enum InstanceChecks {
  private static func child(_ directory: URL) throws -> Process {
    let task = Process()
    task.executableURL = URL(fileURLWithPath: CommandLine.arguments[0])
    task.arguments = [directory.path]
    try task.run()
    return task
  }

  private static func assertStatus(_ task: Process, _ expected: Int32) {
    task.waitUntilExit()
    precondition(task.terminationReason == .exit && task.terminationStatus == expected,
                 "Unexpected lock result: \(task.terminationStatus)")
  }

  static func main() throws {
    let manager = FileManager.default
    if CommandLine.arguments.count == 2 {
      let directory = URL(fileURLWithPath: CommandLine.arguments[1])
      let instance = try MacInstance(directory: directory)
      exit(instance.isPrimary ? 0 : 2)
    }

    let root = manager.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? manager.removeItem(at: root) }
    let first = root.appendingPathComponent("first")
    let second = root.appendingPathComponent("second")
    try withExtendedLifetime(try MacInstance(directory: first)) { owner in
      precondition(owner.isPrimary)
      let competing = try (0..<10).map { _ in try child(first) }
      assertStatus(try child(second), 0)
      for duplicate in competing { assertStatus(duplicate, 2) }
    }
    // The child becomes owner after release even though the lock file remains.
    // Test in a separate process to avoid per-process fcntl semantics.
    assertStatus(try child(first), 0)
    let unsafe = root.appendingPathComponent("unsafe")
    try manager.createDirectory(at: unsafe, withIntermediateDirectories: true)
    try manager.createSymbolicLink(
      at: unsafe.appendingPathComponent(".instance.lock"),
      withDestinationURL: first.appendingPathComponent(".instance.lock"))
    do {
      _ = try MacInstance(directory: unsafe)
      preconditionFailure("Followed a lock file symlink")
    } catch let error as POSIXError {
      precondition(error.code == .ELOOP)
    }
    print("Exclusive launch, independent products, relaunch and symlink refusal passed.")
  }
}
