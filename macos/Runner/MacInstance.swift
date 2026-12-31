import Cocoa

/// One editor per signed-in user and bundle identifier, including launches
/// that bypass Launch Services. The kernel releases the lock on exit, even
/// after a crash. Keep the inode in place so simultaneous launches agree.
final class MacInstance {
  static let current: MacInstance = {
    do {
      let support = try FileManager.default.url(
        for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
      guard let identifier = Bundle.main.bundleIdentifier else {
        throw CocoaError(.fileReadUnknown)
      }
      return try MacInstance(directory: support.appendingPathComponent(identifier, isDirectory: true))
    } catch {
      // Continuing without ownership could expose the same library or MIDI
      // connection to two independent engines.
      let alert = NSAlert()
      alert.messageText = "Unable to start the app"
      alert.informativeText = "Check that your Application Support folder is writable, then try again."
      alert.runModal()
      exit(EXIT_FAILURE)
    }
  }()

  private let descriptor: Int32
  private let owner: pid_t?
  var isPrimary: Bool { owner == nil }

  init(directory: URL) throws {
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    let path = directory.appendingPathComponent(".instance.lock")
    let fd = open(path.path, O_CREAT | O_RDWR | O_CLOEXEC | O_NOFOLLOW | O_NONBLOCK, 0o600)
    guard fd >= 0 else { throw Self.systemError() }

    do {
      var info = stat()
      guard fstat(fd, &info) == 0 else { throw Self.systemError() }
      guard info.st_mode & S_IFMT == S_IFREG, info.st_uid == geteuid() else {
        throw CocoaError(.fileWriteNoPermission)
      }
      owner = try Self.acquire(fd)
      descriptor = fd
    } catch {
      close(fd)
      throw error
    }
  }

  deinit { close(descriptor) }

  private static func systemError() -> POSIXError {
    POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
  }

  /// Read the kernel's ownership record instead of trusting a PID saved to
  /// disk. Retry if the first process exits between SETLK and GETLK.
  private static func acquire(_ fd: Int32) throws -> pid_t? {
    for _ in 0..<8 {
      var lock = flock()
      lock.l_type = Int16(F_WRLCK)
      lock.l_whence = Int16(SEEK_SET)
      if fcntl(fd, F_SETLK, &lock) == 0 { return nil }
      if errno == EINTR { continue }
      guard errno == EACCES || errno == EAGAIN else { throw systemError() }
      guard fcntl(fd, F_GETLK, &lock) == 0 else { throw systemError() }
      if lock.l_type != F_UNLCK && lock.l_pid > 0 { return lock.l_pid }
    }
    throw POSIXError(.EAGAIN)
  }

  /// A forced second process never creates an engine. Send only existing
  /// open-document events to Launch Services and let the owner validate them.
  func activateOwner(documents: [URL]) {
    guard let owner, let app = NSRunningApplication(processIdentifier: owner),
          app.bundleIdentifier == Bundle.main.bundleIdentifier, !app.isTerminated else {
      NSApp.terminate(nil)
      return
    }
    if #available(macOS 14.0, *) { NSApp.yieldActivation(to: app) }
    app.activate(options: [.activateAllWindows])
    guard !documents.isEmpty, let url = app.bundleURL else {
      NSApp.terminate(nil)
      return
    }
    let configuration = NSWorkspace.OpenConfiguration()
    configuration.createsNewApplicationInstance = false
    configuration.activates = true
    NSWorkspace.shared.open(documents, withApplicationAt: url, configuration: configuration) {
      application, error in
      DispatchQueue.main.async {
        if error != nil || application?.processIdentifier != owner {
          let alert = NSAlert()
          alert.messageText = "The document could not be opened"
          alert.informativeText = "Use Import in the running app to select the file again."
          alert.runModal()
        }
        NSApp.terminate(nil)
      }
    }
  }
}
