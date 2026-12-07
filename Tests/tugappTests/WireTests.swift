import Foundation
import Testing
@testable import fake_guest
@testable import TugWire

struct WireTests {
    static let names = Fixtures.all.map(\.name)

    @Test(arguments: names)
    func `every message encodes to its fixture and decodes back`(name: String) throws {
        let sample = Fixtures.all.first { $0.name == name }!.sample
        let url = Bundle.module.url(forResource: name, withExtension: "bin", subdirectory: "Fixtures")!
        let bytes = try Data(contentsOf: url)
        #expect(sample.bytes == bytes)

        let header = try bytes.withUnsafeBytes { try Header($0) }
        #expect(header.length == bytes.count - Wire.headerSize)
        let payload = bytes.dropFirst(Wire.headerSize)
        switch sample {
        case .guest(let message, let surface):
            #expect(header.surface == surface)
            #expect(try GuestMessage.decode(type: header.type, payload: Data(payload)) == message)
        case .host(let message, let surface):
            #expect(header.surface == surface)
            #expect(try HostMessage.decode(type: header.type, payload: Data(payload)) == message)
        }
    }

    @Test func `a compressed frame gives back the pixels of each damage rectangle`() throws {
        let url = Bundle.module.url(forResource: "frame-lz4", withExtension: "bin", subdirectory: "Fixtures")!
        let bytes = try Data(contentsOf: url)
        let header = try bytes.withUnsafeBytes { try Header($0) }
        guard case .frame(let frame) = try GuestMessage.decode(type: header.type, payload: Data(bytes.dropFirst(Wire.headerSize))) else {
            Issue.record("not a frame")
            return
        }
        var scratch: [UInt8] = []
        let pixels = try frame.withPixels(scratch: &scratch) { Array($0) }
        #expect(pixels.count == 64 * 32 * 4 + 16 * 8 * 4)
        #expect(Array(pixels[0..<4]) == [0x20, 0x40, 0x60, 0xFF])
        #expect(Array(pixels[64 * 32 * 4 ..< 64 * 32 * 4 + 4]) == [0xFF, 0x00, 0x00, 0xFF])
        #expect(Array(pixels.suffix(4)) == [0xFF, 0x00, 0x00, 0xFF])
    }

    @Test func `a frame whose rectangles leave the buffer is refused`() {
        var payload = Fixtures.all.first { $0.name == "frame-raw" }!.sample.bytes.dropFirst(Wire.headerSize)
        payload[payload.startIndex + 24] = 3
        #expect(throws: WireError.self) { try GuestMessage.decode(type: 20, payload: Data(payload)) }
    }

    @Test func `an unknown message type is skipped, not an error`() throws {
        #expect(try GuestMessage.decode(type: 47, payload: Data("{}".utf8)) == nil)
        #expect(try HostMessage.decode(type: 79, payload: Data()) == nil)
    }

    static let lz4Samples: [String: [UInt8]] = {
        var random = SystemRandomNumberGenerator()
        var mixed: [UInt8] = []
        while mixed.count < 300_000 {
            let period = Int.random(in: 1...40, using: &random)
            let pattern = (0..<period).map { _ in UInt8.random(in: 0...255, using: &random) }
            let run = Int.random(in: 1...300, using: &random)
            mixed += (0..<run).map { pattern[$0 % period] }
            mixed += (0..<Int.random(in: 0...40, using: &random)).map { _ in UInt8.random(in: 0...255, using: &random) }
        }
        return [
            "one colour": Array([UInt8]([0x80, 0x40, 0x33, 0xFF]).repeated(160_000)),
            "stripes": (0..<400).flatMap { row in [UInt8](repeating: UInt8(row / 8 * 15 & 0xFF), count: 4 * 300) },
            "noise": (0..<200_000).map { _ in UInt8.random(in: 0...255, using: &random) },
            "short and long repeats": mixed,
        ]
    }()

    @Test(arguments: lz4Samples.keys.sorted())
    func `LZ4 gives back the bytes it was given`(sample: String) throws {
        let input = Data(Self.lz4Samples[sample]!)
        let packed = try #require(LZ4.compress(input))
        var output = [UInt8](repeating: 0, count: input.count)
        #expect(output.withUnsafeMutableBytes { LZ4.decompress(packed, into: $0.baseAddress!, expected: input.count) })
        #expect(output == Array(input))
    }

    // A guest could send anything; a block that lies about its lengths or offsets must not write past the frame.
    @Test func `a damaged LZ4 block writes nothing past the frame`() throws {
        let input = Data(Self.lz4Samples["short and long repeats"]!.prefix(20_000))
        let packed = try #require(LZ4.compress(input))
        var random = SystemRandomNumberGenerator()
        for _ in 0..<2000 {
            var damaged = packed
            for _ in 0..<Int.random(in: 1...4, using: &random) {
                damaged[Int.random(in: 0..<damaged.count, using: &random)] = UInt8.random(in: 0...255, using: &random)
            }
            var output = [UInt8](repeating: 0xA5, count: input.count + 64)
            _ = output.withUnsafeMutableBytes { LZ4.decompress(damaged, into: $0.baseAddress!, expected: input.count) }
            #expect(output.suffix(64).allSatisfy { $0 == 0xA5 })
        }
    }
}

private extension Array {
    func repeated(_ times: Int) -> [Element] {
        (0..<times).flatMap { _ in self }
    }
}
