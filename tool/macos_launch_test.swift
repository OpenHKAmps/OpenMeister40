// Run only against trusted local builds in an idle test account. This opens
// windows and uses the normal local app profile. No MIDI route is selected.
// See docs/desktop.md for invocation and evidence limits.
import AppKit
import Foundation

/// Launch only the requested test binaries. Refuse to touch an existing user's session.
struct TestApplication {
  let url: URL
  let id: String
  let executable: URL
  let arch: String

  init(path: String, arch: String) throws {
    url = URL(fileURLWithPath: path).standardizedFileURL
    guard let bundle = Bundle(url: url), let name = bundle.bundleIdentifier,
          let binary = bundle.executableURL else { throw Check.failure("Bad app bundle") }
    id = name
    executable = binary
    self.arch = arch
  }

  var processes: [NSRunningApplication] {
    NSRunningApplication.runningApplications(withBundleIdentifier: id)
  }

  func launch() throws -> Process {
    let task = Process()
    task.executableURL = URL(fileURLWithPath: "/usr/bin/arch")
    task.arguments = ["-" + arch, executable.path]
    task.standardInput = FileHandle.nullDevice
    try task.run()
    return task
  }
}

enum Check: Error { case failure(String) }

func poll(_ name: String, timeout: TimeInterval = 18, condition: () -> Bool) throws {
  let until = Date(timeIntervalSinceNow: timeout)
  while !condition() {
    if Date() > until { throw Check.failure("Timed out " + name) }
    RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.075))
  }
}

func hasWindow(_ pid: pid_t) -> Bool {
  let options: CGWindowListOption = [.optionOnScreenOnly, .excludeDesktopElements]
  guard let list = CGWindowListCopyWindowInfo(options, kCGNullWindowID) as? [[String: Any]] else {
    return false
  }
  return list.contains {
    guard $0[kCGWindowOwnerPID as String] as? pid_t == pid,
          $0[kCGWindowLayer as String] as? Int == 0,
          let bounds = $0[kCGWindowBounds as String] as? [String: Any],
          let width = bounds["Width"] as? Double,
          let height = bounds["Height"] as? Double else { return false }
    return width >= 300 && height >= 280
  }
}

func close(_ child: Process) throws {
  guard child.isRunning,
        let app = NSRunningApplication(processIdentifier: child.processIdentifier),
        app.terminate() else {
    throw Check.failure("Cannot request normal exit")
  }
  try poll("clean exit", timeout: 8) { !child.isRunning }
  guard child.terminationReason == .exit && child.terminationStatus == 0 else {
    throw Check.failure("Abnormal shutdown: \(child.terminationStatus)")
  }
}

func exercise(_ products: [TestApplication]) throws {
  let front = NSWorkspace.shared.frontmostApplication
  var owned = [Process]()
  defer {
    // Forced cleanup can only run after a failed assertion.
    for child in owned.reversed() where child.isRunning { child.terminate() }
    front?.activate(options: [])
  }
  for product in products {
    guard product.processes.isEmpty else {
      throw Check.failure("An existing process for \(product.id) is running. Aborted.")
    }
  }
  for product in products {
    let first = try product.launch()
    owned.append(first)
    try poll("first window " + product.id, timeout: 35) {
      !first.isRunning || hasWindow(first.processIdentifier)
    }
    guard first.isRunning else {
      throw Check.failure("\(product.id) exited on launch with \(first.terminationStatus)")
    }
    print("Visible", product.id, product.arch, first.processIdentifier)
    fflush(stdout)
  }
  let originals = owned
  for (product, first) in zip(products, originals) {
    let others = try (0..<4).map { _ -> Process in
      let instance = try product.launch()
      owned.append(instance)
      return instance
    }
    try poll("duplicate exit for " + product.id) { others.allSatisfy { !$0.isRunning } }
    guard others.allSatisfy({ $0.terminationReason == .exit && $0.terminationStatus == 0 }) else {
      throw Check.failure("Secondary returned failure for \(product.id)")
    }
    try poll("one active instance " + product.id) {
      product.processes.map(\.processIdentifier) == [first.processIdentifier] &&
      first.isRunning && hasWindow(first.processIdentifier)
    }
    let launch = Process()
    launch.executableURL = URL(fileURLWithPath: "/usr/bin/open")
    launch.arguments = ["-n", "-W", product.url.path]
    try launch.run()
    defer { if launch.isRunning { launch.terminate() } }
    try poll("Finder-style forced open " + product.id, timeout: 10) { !launch.isRunning }
    guard launch.terminationStatus == 0, first.isRunning else {
      throw Check.failure("Unexpected forced-open result")
    }
    try poll("retained existing process " + product.id) {
      product.processes.map(\.processIdentifier) == [first.processIdentifier] &&
      hasWindow(first.processIdentifier)
    }
    print("Kept original window after four concurrent duplicates and open -n", product.id)
    fflush(stdout)
  }
  for (product, first) in zip(products, originals) {
    guard first.isRunning, hasWindow(first.processIdentifier) else {
      throw Check.failure("Another app was closed or hidden during activation.")
    }
    try close(first)
    try poll("exit " + product.id) { !first.isRunning && product.processes.isEmpty }
    let relaunched = try product.launch()
    owned.append(relaunched)
    try poll("relaunch " + product.id) { hasWindow(relaunched.processIdentifier) }
    try close(relaunched)
    try poll("relaunch cleanup") { !relaunched.isRunning }
    print("Relaunch passed", product.id)
    fflush(stdout)
  }
}

do {
  let args = CommandLine.arguments
  guard args.count >= 3, ["arm64","x86_64"].contains(args[1]) else {
    throw Check.failure("Usage: launch {arm64|x86_64} /path/Product.app ...")
  }
  let products = try args.dropFirst(2).map { try TestApplication(path: $0, arch: args[1]) }
  let ids = products.map(\.id)
  let suite: Set<String> = [
    "org.openhkamp.openmeister40", "org.openhkamp.openmeister36", "org.openhkamp.openwmi",
  ]
  guard Set(ids).isSubset(of: suite), Set(ids).count == ids.count else {
    throw Check.failure("Supply one trusted local build per product.")
  }
  try exercise(products)
} catch {
  fputs("Launch check failed: \(error)\n", stderr)
  exit(1)
}
