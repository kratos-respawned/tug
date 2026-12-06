import Foundation

struct SeededRandom: RandomNumberGenerator {
    private var state: UInt64

    init(_ seed: UInt64) { state = seed }
    init(_ text: String) { state = Noise.hash(text) }

    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var mixed = state
        mixed = (mixed ^ (mixed >> 30)) &* 0xBF58_476D_1CE4_E5B9
        mixed = (mixed ^ (mixed >> 27)) &* 0x94D0_49BB_1331_11EB
        return mixed ^ (mixed >> 31)
    }
}

enum Noise {
    static func hash(_ text: String) -> UInt64 {
        text.utf8.reduce(0xCBF2_9CE4_8422_2325) { ($0 ^ UInt64($1)) &* 0x100_0000_01B3 }
    }

    static func hex(_ text: String, length: Int = 64) -> String {
        var random = SeededRandom(text)
        return String((0..<length).map { _ in "0123456789abcdef".randomElement(using: &random)! })
    }

    static func smooth(_ seed: UInt64, at time: Double) -> Double {
        let step = floor(time)
        let blend = time - step
        let eased = blend * blend * (3 - 2 * blend)
        return point(seed, Int64(step)) * (1 - eased) + point(seed, Int64(step) + 1) * eased
    }

    private static func point(_ seed: UInt64, _ step: Int64) -> Double {
        var random = SeededRandom(seed ^ UInt64(bitPattern: step) &* 0x2545_F491_4F6C_DD1D)
        return Double(random.next() >> 11) / Double(1 << 53)
    }
}
