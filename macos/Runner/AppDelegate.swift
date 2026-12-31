import Cocoa
import FlutterMacOS

@main
class AppDelegate: FlutterAppDelegate {
  // AppKit can deliver files before applicationDidFinishLaunching.
  private var pendingOpens: [URL] = []

  override func application(_ application: NSApplication, open urls: [URL]) {
    guard MacInstance.current.isPrimary else {
      pendingOpens += urls.filter { $0.isFileURL && $0.pathExtension.lowercased() == "gm40memory" }
      return
    }
    MemoryDocuments.shared.cancelClose()
    MemoryDocuments.shared.open(urls)
    revealWindow()
  }

  override func applicationDidFinishLaunching(_ notification: Notification) {
    guard MacInstance.current.isPrimary else {
      MacInstance.current.activateOwner(documents: pendingOpens)
      return
    }
    revealWindow()
  }

  override func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
    MemoryDocuments.shared.cancelClose()
    revealWindow()
    return false
  }

  private func revealWindow() {
    guard MacInstance.current.isPrimary, let window = mainFlutterWindow else { return }
    if window.isMiniaturized { window.deminiaturize(nil) }
    window.makeKeyAndOrderFront(nil)
  }

  override func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
    return true
  }

  override func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
    if MemoryDocuments.shared.closeTimedOut { return .terminateNow }
    // Keep Flutter's event loop running to receive the pending method replies.
    // Once drained, pass the renewed request through Flutter's own exit path.
    if MemoryDocuments.shared.deferClose({ sender.terminate(nil) }) {
      return .terminateCancel
    }
    return super.applicationShouldTerminate(sender)
  }

  override func applicationSupportsSecureRestorableState(_ app: NSApplication) -> Bool {
    return true
  }
}
