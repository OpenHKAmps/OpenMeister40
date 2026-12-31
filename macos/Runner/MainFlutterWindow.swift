import Cocoa
import FlutterMacOS

class MainFlutterWindow: NSWindow {
  override func close() {
    // This is the sole editor window. During a batch use the same deferred
    // quit path as Command-Q so closing the view cannot detach the messenger.
    if MemoryDocuments.shared.hasWork && !MemoryDocuments.shared.closeTimedOut {
      NSApp.terminate(nil)
      return
    }
    super.close()
  }

  override func awakeFromNib() {
    // Decide ownership before creating Flutter, registering MIDI or opening storage.
    guard MacInstance.current.isPrimary else {
      super.awakeFromNib()
      return
    }
    let flutterViewController = FlutterViewController()
    let windowFrame = self.frame
    self.contentViewController = flutterViewController
    self.setFrame(windowFrame, display: true)

    RegisterGeneratedPlugins(registry: flutterViewController)

    MemoryDocuments.shared.attach(flutterViewController.engine.binaryMessenger)
    super.awakeFromNib()
  }
}
