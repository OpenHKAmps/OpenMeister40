// Standalone host. No app controllers, virtual destinations or default route.
import Cocoa
import FlutterMacOS
import flutter_midi_command_darwin

_ = NSApplication.shared
let mode = CommandLine.arguments.dropFirst().first
let showPanel = mode == "--faceplate" || mode == "--preview"
NSApp.setActivationPolicy(showPanel ? .accessory : .prohibited)
let project = FlutterDartProject(precompiledDartBundle: Bundle.main)
project.dartEntrypointArguments = Array(CommandLine.arguments.dropFirst())
let engine = FlutterEngine(name: "OpenMeister40Probe", project: project, allowHeadlessExecution: true)
guard engine.run(withEntrypoint: nil) else { exit(1) }
SwiftFlutterMidiCommandPlugin.register(with: engine.registrar(forPlugin: "SwiftFlutterMidiCommandPlugin"))
var window: NSWindow?
if showPanel {
    let controller = FlutterViewController(engine: engine, nibName: nil, bundle: nil)
    let view = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 950, height: 694),
                        styleMask: [.titled, .miniaturizable, .resizable, .closable],
                        backing: .buffered, defer: false)
    view.title = "OpenMeister   •   Read-only monitor   •   No live edits"
    view.isReleasedWhenClosed = false
    view.contentViewController = controller
    view.setContentSize(NSSize(width: 950, height: 694))
    view.contentMinSize = NSSize(width: 375, height: 400)
    if mode == "--preview" { view.title = "OpenMeister   •   Synthetic monitor check" }
    if let visible = NSScreen.main?.visibleFrame {
        view.setFrameTopLeftPoint(NSPoint(x: visible.minX + 40, y: visible.maxY - 40))
    }
    window = view
    view.orderFrontRegardless()
    // Closing the window never leaves a hidden monitor on the selected port.
    NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification,
        object: view, queue: .main) { _ in exit(2) }
}
let maxSeconds = (showPanel || mode == "--workstation") ? 1920 : 90
DispatchQueue.main.asyncAfter(deadline: .now() + .seconds(maxSeconds)) {
    fputs("Probe host timed out. Treat any files as incomplete.\n", stderr)
    exit(1)
}
if showPanel { NSApp.run() } else { RunLoop.main.run() }
