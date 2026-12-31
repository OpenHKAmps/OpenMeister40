import Foundation
import FlutterMacOS

/// A real Flutter standard codec with a local messenger in place of Dart.
/// Files stay in a fresh temporary directory. No app profile or device opens.
final class DocumentMessenger: NSObject, FlutterBinaryMessenger {
  private let codec = FlutterStandardMethodCodec.sharedInstance()
  private var handler: FlutterBinaryMessageHandler?
  var received: [String] = []
  var payloads: [Data] = []
  var holdReplies = false
  var pendingReply: FlutterBinaryReply?

  func send(onChannel channel: String, message: Data?) {
    send(onChannel: channel, message: message, binaryReply: nil)
  }

  func send(onChannel channel: String, message: Data?, binaryReply: FlutterBinaryReply?) {
    precondition(channel == "org.openhkamp.openmeister40/documents")
    let call = codec.decodeMethodCall(message!)
    received.append(call.method)
    if let bytes = call.arguments as? FlutterStandardTypedData {
      payloads.append(bytes.data)
    }
    precondition(pendingReply == nil, "Sent a second file before Dart replied")
    pendingReply = binaryReply
    if !holdReplies { acknowledge() }
  }

  func acknowledge() {
    let reply = pendingReply
    pendingReply = nil
    reply?(codec.encodeSuccessEnvelope(nil))
  }

  func setMessageHandlerOnChannel(
    _ channel: String, binaryMessageHandler handler: FlutterBinaryMessageHandler?
  ) -> FlutterBinaryMessengerConnection {
    self.handler = handler
    return 1
  }

  func cleanUpConnection(_ connection: FlutterBinaryMessengerConnection) {}

  func ready() {
    let method = FlutterMethodCall(methodName: "ready", arguments: nil)
    handler!(codec.encode(method)) { _ in }
  }
}

@main
struct DocumentChecks {
  static func waitFor(_ condition: () -> Bool) {
    let deadline = Date().addingTimeInterval(10)
    while !condition() && Date() < deadline {
      RunLoop.main.run(until: Date().addingTimeInterval(0.01))
    }
    precondition(condition(), "Document delivery timed out")
  }

  static func main() throws {
    let manager = FileManager.default
    let directory = manager.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try manager.createDirectory(at: directory, withIntermediateDirectories: false)
    defer { try? manager.removeItem(at: directory) }
    let first = directory.appendingPathComponent("Jazz.gm40memory")
    let second = directory.appendingPathComponent("Drive.GM40MEMORY")
    let large = directory.appendingPathComponent("Oversize.gm40memory")
    let unrelated = directory.appendingPathComponent("Unrelated.txt")
    try Data([1, 2]).write(to: first)
    try Data([3, 4]).write(to: second)
    try Data(count: 4 * 1024 * 1024 + 1).write(to: large)
    try Data([5, 6]).write(to: unrelated)

    let messenger = DocumentMessenger()
    let documents = MemoryDocuments.shared
    documents.open([first, unrelated, large])
    documents.attach(messenger)
    precondition(messenger.received.isEmpty)
    messenger.ready()
    documents.open([second])
    waitFor { messenger.received.count == 3 }
    precondition(messenger.received == ["open", "error", "open"])
    precondition(messenger.payloads == [Data([1, 2]), Data([3, 4])])
    precondition(!documents.deferClose { preconditionFailure("No files pending") })

    // Simulate a slow Dart catalog. No close callback can run while any
    // document is waiting to be opened or acknowledged.
    var closes = 0
    messenger.holdReplies = true
    documents.open(Array(repeating: first, count: 12))
    precondition(documents.deferClose { closes += 1 })
    precondition(documents.deferClose { preconditionFailure("Duplicate close") })
    for _ in 0..<12 {
      waitFor { messenger.pendingReply != nil }
      precondition(closes == 0)
      messenger.acknowledge()
    }
    precondition(closes == 1 && !documents.hasWork)
    documents.open([second])
    precondition(documents.deferClose { closes += 1 })
    documents.cancelClose()
    waitFor { messenger.pendingReply != nil }
    messenger.acknowledge()
    precondition(closes == 1 && !documents.hasWork)

    // A startup failure can leave a queued file without a ready signal.
    let stalled = MemoryDocuments(closeTimeout: 0.05)
    stalled.open([first])
    precondition(stalled.deferClose { closes += 1 })
    waitFor { closes == 2 }
    precondition(stalled.closeTimedOut && stalled.hasWork)
    print("Apple receiver passed ordered delivery, deferred close, cancellation and timeout.")
  }
}
