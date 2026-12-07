import Foundation
import IOSurface
import Testing
@testable import tugapp
import TugWire

struct SurfaceBuffersTests {
    private let width = 64, height = 16

    // The screen shows each buffer in turn, so every buffer must hold the whole picture after its frame, not only
    // the damage that frame carried, whichever way each frame's pixels came: in the message, or in the canvas file
    // with the guest falling back to the message when it cannot write one.
    @Test func `every picture shows all the damage sent so far`() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let buffers = SurfaceBuffers(session: "s1", surface: 7, canvasFolder: folder)
        var expected = [UInt8](repeating: 0, count: width * height * 4)
        var random = SystemRandomNumberGenerator()
        var damages = [[Rect(x: 0, y: 0, width: width, height: height)]]
        for _ in 0..<60 {
            let count = Int.random(in: 1...3, using: &random)
            damages.append((0..<count).map { _ in
                let x = Int.random(in: 0..<width, using: &random), y = Int.random(in: 0..<height, using: &random)
                let wide = Bool.random(using: &random)
                return Rect(x: wide ? 0 : x, y: y, width: wide ? width : Int.random(in: 1...(width - x), using: &random),
                            height: Int.random(in: 1...(height - y), using: &random))
            })
            if Bool.random(using: &random) { damages.append(damages[damages.count - 2]) }
        }
        for (index, damage) in damages.enumerated() {
            var pixels: [UInt8] = []
            for rect in damage {
                for y in rect.y..<rect.y + rect.height {
                    for x in rect.x..<rect.x + rect.width {
                        let pixel: [UInt8] = [UInt8(index & 0xFF), UInt8(x), UInt8(y), 0xFF]
                        pixels += pixel
                        expected.replaceSubrange((y * width + x) * 4 ..< (y * width + x + 1) * 4, with: pixel)
                    }
                }
            }
            let frame: Frame
            if Bool.random(using: &random) {
                frame = Frame(sharedWidth: width, height: height, scale: 2, opaque: true, damage: damage)
                try Data(expected).write(to: folder.appending(path: frame.canvasName(session: "s1", surface: 7)))
            } else {
                frame = Frame(width: width, height: height, scale: 2, opaque: true, damage: damage, pixels: Data(pixels),
                              compress: Bool.random(using: &random))
            }
            let picture = try #require(try buffers.draw(frame))
            #expect(shown(picture.buffer) == expected, "frame \(index): \(damage)")
        }
    }

    private func shown(_ buffer: IOSurface) -> [UInt8] {
        buffer.lock(options: .readOnly, seed: nil)
        defer { buffer.unlock(options: .readOnly, seed: nil) }
        return (0..<height).flatMap { row in
            Array(UnsafeRawBufferPointer(start: buffer.baseAddress + row * buffer.bytesPerRow, count: width * 4))
        }
    }
}
