// Run only on locally produced exports. Verify Apple Foundation can unarchive
// GM40 v1 with surrogate model classes. This does not execute the official app.
import Foundation

final class Memory: NSObject, NSSecureCoding {
    static var supportsSecureCoding: Bool { true }
    func encode(with coder: NSCoder) { fatalError("Read-only surrogate") }

    required init?(coder: NSCoder) {
        guard coder.decodeInteger(forKey: "version") == 1,
              let name = coder.decodeObject(of: NSString.self, forKey: "name"),
              let records = coder.decodeObject(of: [NSMutableArray.self, Preset.self], forKey: "presets") as? [Preset],
              records.count == 128,
              records.enumerated().allSatisfy({ $0.offset == $0.element.number })
        else { return nil }
        print("\(name): \(records.count) slots")
    }
}

final class Preset: NSObject, NSSecureCoding {
    static var supportsSecureCoding: Bool { true }
    let number: Int
    func encode(with coder: NSCoder) { fatalError("Read-only surrogate") }

    required init?(coder: NSCoder) {
        guard coder.decodeInteger(forKey: "version") == 1 else { return nil }
        number = coder.decodeInteger(forKey: "presetNumber")
        for key in ["name", "author"] {
            _ = coder.decodeObject(of: NSString.self, forKey: key)
        }
        for key in ["gain", "volume", "bass", "mid", "treble", "presence",
                    "resonance", "delayLevel", "delayFeedback", "reverbLevel",
                    "modRate", "modIntensity"] {
            guard coder.containsValue(forKey: key),
                  (0...100).contains(coder.decodeFloat(forKey: key)) else { return nil }
        }
        guard (51...1360).contains(coder.decodeFloat(forKey: "delayTime")) else { return nil }
    }
}

precondition(CommandLine.arguments.count > 1, "Pass one or more GM40 export paths.")
for path in CommandLine.arguments.dropFirst() {
    let bytes = try Data(contentsOf: URL(fileURLWithPath: path))
    let decoder = try NSKeyedUnarchiver(forReadingFrom: bytes)
    decoder.requiresSecureCoding = true
    decoder.setClass(Memory.self, forClassName: "GM40Memory")
    decoder.setClass(Preset.self, forClassName: "GM40Preset")
    guard decoder.decodeObject(of: Memory.self, forKey: NSKeyedArchiveRootObjectKey) != nil
    else { fatalError("Cannot decode \(path)") }
    decoder.finishDecoding()
}
