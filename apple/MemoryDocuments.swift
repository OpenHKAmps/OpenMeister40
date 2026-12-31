import Foundation
#if os(iOS)
import Flutter
#else
import FlutterMacOS
#endif

/// One queue shared by the single-window Apple hosts. Wait for Dart to load
/// its catalog, then deliver one bounded file at a time, even on cold launch.
final class MemoryDocuments {
  static let shared = MemoryDocuments()
  private var channel: FlutterMethodChannel?
  private var pending: [URL] = []
  private var ready = false
  private var busy = false
  var hasWork: Bool { busy || !pending.isEmpty }

  // Closing must keep the engine alive until the last Dart catalog write
  // returns. Bound inactivity, not the total time spent importing a batch.
  private let closeTimeout: TimeInterval
  private var closeTimer: Timer?
  private var onClose: (() -> Void)?
  private(set) var closeTimedOut = false

  init(closeTimeout: TimeInterval = 15) {
    self.closeTimeout = closeTimeout
  }

  func deferClose(_ resume: @escaping () -> Void) -> Bool {
    guard hasWork, !closeTimedOut else { return false }
    if onClose == nil {
      onClose = resume
      watchProgress()
    }
    return true
  }

  func cancelClose() {
    closeTimer?.invalidate()
    closeTimer = nil
    onClose = nil
    closeTimedOut = false
  }

  private func watchProgress() {
    guard let resume = onClose else { return }
    closeTimer?.invalidate()
    guard hasWork else {
      cancelClose()
      resume()
      return
    }
    closeTimer = Timer.scheduledTimer(withTimeInterval: closeTimeout, repeats: false) {
      [weak self] _ in
      guard let self, let resume = self.onClose else { return }
      NSLog("Closing with unfinished imports after a stalled document delivery.")
      self.cancelClose()
      self.closeTimedOut = true
      resume()
    }
  }

  func attach(_ messenger: FlutterBinaryMessenger) {
    ready = false
    let channel = FlutterMethodChannel(name: "org.openhkamp.openmeister40/documents", binaryMessenger: messenger)
    self.channel = channel
    channel.setMethodCallHandler { [weak self] call, result in
      guard call.method == "ready" else {
        result(FlutterMethodNotImplemented)
        return
      }
      self?.ready = true
      result(nil)
      self?.drain()
    }
  }

  func open(_ urls: [URL]) {
    pending.append(contentsOf: urls.filter { $0.isFileURL && $0.pathExtension.lowercased() == "gm40memory" })
    drain()
  }

  private func drain() {
    guard let channel, ready, !busy, !pending.isEmpty else { return }
    busy = true
    let url = pending.removeFirst()
    DispatchQueue.global(qos: .userInitiated).async {
      let data = try? Self.read(url)
      DispatchQueue.main.async {
        let done: FlutterResult = { _ in
          self.busy = false
          self.drain()
          self.watchProgress()
        }
        if let data {
          channel.invokeMethod("open", arguments: FlutterStandardTypedData(bytes: data), result: done)
        } else {
          channel.invokeMethod("error", arguments: "Cannot read memory. Select a local file up to 4 MiB.", result: done)
        }
      }
    }
  }

  private static func read(_ url: URL) throws -> Data {
    let scoped = url.startAccessingSecurityScopedResource()
    defer { if scoped { url.stopAccessingSecurityScopedResource() } }
    let limit = 4 * 1024 * 1024
    let info = try url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
    guard info.isRegularFile == true, let size = info.fileSize, size > 0, size <= limit else {
      throw CocoaError(.fileReadCorruptFile)
    }
    let file = try FileHandle(forReadingFrom: url)
    defer { try? file.close() }
    guard let data = try file.read(upToCount: limit + 1), data.count == size else {
      throw CocoaError(.fileReadCorruptFile)
    }
    return data
  }
}
