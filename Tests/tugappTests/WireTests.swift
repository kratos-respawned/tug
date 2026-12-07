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
}
