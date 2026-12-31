// Headless macOS test host. The only endpoint used for transmission is
// created here and identified to Dart by both a UUID and the exact pair ID.
import Cocoa
import CoreMIDI
import FlutterMacOS
import flutter_midi_command_darwin

func requireSuccess(_ status: OSStatus, _ operation: String) {
    if status != noErr {
        fputs("\(operation) failed with status \(status)\n", stderr)
        exit(1)
    }
}

_ = NSApplication.shared
NSApp.setActivationPolicy(.prohibited)
let name = "OpenMeister40-\(UUID().uuidString)"
var client = MIDIClientRef()
var source = MIDIEndpointRef()
var destination = MIDIEndpointRef()
requireSuccess(MIDIClientCreate(name as CFString, nil, nil, &client), "Create client")
requireSuccess(MIDISourceCreate(client, name as CFString, &source), "Create source")

// Synthetic, independently framed response. Each preset's gain low byte
// equals its index, so reordered or lost chunks are detectable.
func frame(_ direction: UInt8, _ command: UInt8, _ payload: [UInt8] = []) -> [UInt8] {
    let body: [UInt8] = [0xf0, 0, 0x20, 0x44, 0, 0x10, 0, direction, 0, command] + payload
    return body + [body.reduce(0, ^) & 127, 0xf7]
}
var records = [UInt8](repeating: 0, count: 128 * 32)
for slot in 0..<128 { records[slot * 32 + 1] = UInt8(slot) }
let response = frame(10, 0x41, records)
let bankRequest = frame(9, 1)
let allowed = [frame(9, 0x10), frame(9, 0, [0, 0, 127]), bankRequest]

// Emit only into this test source. Each list contains a short fragment to
// exercise reassembly across native callbacks.
func sendBank(to source: MIDIEndpointRef) {
    response.withUnsafeBufferPointer { bytes in
        for offset in stride(from: 0, to: bytes.count, by: 173) {
            var list = MIDIPacketList()
            withUnsafeMutablePointer(to: &list) { pointer in
                let head = MIDIPacketListInit(pointer)
                let count = min(173, bytes.count - offset)
                let data = bytes.baseAddress!.advanced(by: offset)
                _ = MIDIPacketListAdd(pointer, MemoryLayout<MIDIPacketList>.size,
                                      head, 0, count, data)
                requireSuccess(MIDIReceived(source, pointer), "Send bank fragment")
            }
        }
    }
}
let echoSource = source
let status = MIDIDestinationCreateWithBlock(client, name as CFString, &destination) {
    packets, _ in
    guard packets.pointee.numPackets == 1 else { return }
    var packet = packets.pointee.packet
    let count = Int(packet.length)
    guard count == 12 || count == 15 else { return }
    let request = withUnsafeBytes(of: &packet.data) { Array($0.prefix(count)) }
    guard allowed.contains(request) else { return }
    MIDIReceived(echoSource, packets)
    if request == bankRequest {
        DispatchQueue.main.async { sendBank(to: echoSource) }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) {
            requireSuccess(MIDIEndpointDispose(echoSource), "Remove test source")
            requireSuccess(MIDIEndpointDispose(destination), "Remove test destination")
        }
    }
}
requireSuccess(status, "Create destination")

let project = FlutterDartProject(precompiledDartBundle: Bundle.main)
project.dartEntrypointArguments = [name, "\(destination):\(source)"]
let engine = FlutterEngine(name: "OpenMeister40MIDI", project: project, allowHeadlessExecution: true)
guard engine.run(withEntrypoint: nil) else { exit(1) }
SwiftFlutterMidiCommandPlugin.register(with: engine.registrar(forPlugin: "SwiftFlutterMidiCommandPlugin"))
DispatchQueue.main.asyncAfter(deadline: .now() + 30) {
    fputs("CoreMIDI check timed out\n", stderr)
    exit(1)
}
RunLoop.main.run()
