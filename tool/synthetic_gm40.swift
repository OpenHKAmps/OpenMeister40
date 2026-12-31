// Build an independent GM40 v1 archive with Apple Foundation. This
// verification fixture contains no artist settings or application code.
import Foundation

@objc(GM40Memory)
final class SyntheticMemory: NSObject, NSSecureCoding {
    static var supportsSecureCoding: Bool { true }
    required init?(coder: NSCoder) { return nil }
    override init() { super.init() }

    func encode(with coder: NSCoder) {
        coder.encode(1, forKey: "version")
        coder.encode("Écho 🎸", forKey: "name")
        coder.encode(false, forKey: "readonly")
        coder.encode(127, forKey: "activePresetNumber")
        let slots = NSMutableArray()
        for number in 0..<128 { slots.add(SyntheticPreset(number)) }
        coder.encode(slots, forKey: "presets")
    }
}

@objc(GM40Preset)
final class SyntheticPreset: NSObject, NSSecureCoding {
    static var supportsSecureCoding: Bool { true }
    let index: Int

    required init?(coder: NSCoder) { return nil }
    init(_ index: Int) { self.index = index }

    func encode(with coder: NSCoder) {
        coder.encode(1, forKey: "version")
        coder.encode(index, forKey: "presetNumber")
        coder.encode(127, forKey: "presetBank")
        coder.encode(index % 4, forKey: "soundChannel")
        coder.encode(index % 4, forKey: "modType")
        coder.encode(index % 4, forKey: "speakerPower")
        coder.encode(index % 5 == 0, forKey: "speakerOff")
        coder.encode(index % 2 == 1, forKey: "boost")
        coder.encode(false, forKey: "fxLoop")
        coder.encode(true, forKey: "noiseGate")
        let title: String? = index == 0 ? nil : (index == 1 ? "" : "旋律 \(index)")
        coder.encode(title, forKey: "name")
        coder.encode("Auteur / 작가", forKey: "author")
        for key in ["gain", "volume", "bass", "mid", "treble", "presence",
                    "resonance", "delayLevel", "delayFeedback", "reverbLevel",
                    "modRate", "modIntensity"] {
            coder.encode(Float(index) / 3, forKey: key)
        }
        // A non-grid CGFloat-style field that cannot be represented in float32.
        coder.encode(151.123456789 + Double(index), forKey: "delayTime")
    }
}

precondition(CommandLine.arguments.count == 2, "Provide a new output path.")
let data = try NSKeyedArchiver.archivedData(
    withRootObject: SyntheticMemory(), requiringSecureCoding: true
)
try data.write(to: URL(fileURLWithPath: CommandLine.arguments[1]), options: .withoutOverwriting)
