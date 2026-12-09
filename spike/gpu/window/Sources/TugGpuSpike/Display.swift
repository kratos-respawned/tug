import CKrun
import Foundation
import os

final class Frame {
    let pixels: UnsafeMutableRawPointer
    let width: Int
    let height: Int
    let format: UInt32
    var bytesPerRow: Int { width * 4 }
    var size: Int { bytesPerRow * height }

    init(width: Int, height: Int, format: UInt32) {
        self.width = width
        self.height = height
        self.format = format
        pixels = UnsafeMutableRawPointer.allocate(byteCount: width * height * 4, alignment: 16384)
    }

    deinit { pixels.deallocate() }
}

final class Screen {
    private var lock = os_unfair_lock()
    private var frames: [Frame] = []
    private var writing: Int?
    private var ready: Int?
    private var showing: Int?
    private var presented = 0

    func configure(width: Int, height: Int, format: UInt32) {
        locked {
            if let first = frames.first, first.width == width, first.height == height, first.format == format { return }
            frames = (0..<3).map { _ in Frame(width: width, height: height, format: format) }
            writing = nil; ready = nil; showing = nil
        }
        log("scanout \(width)x\(height) format \(format)")
    }

    func disable() {
        locked { frames = []; writing = nil; ready = nil; showing = nil }
        log("scanout disabled")
    }

    func alloc() -> (Int32, UnsafeMutableRawPointer, Int)? {
        locked {
            for i in frames.indices where i != ready && i != showing {
                writing = i
                return (Int32(i), frames[i].pixels, frames[i].size)
            }
            return nil
        }
    }

    /// A frame the guest finished; the window picks up the newest one at its next display refresh.
    func present(_ id: Int32) -> Bool {
        locked {
            guard writing == Int(id) else { return false }
            writing = nil
            ready = Int(id)
            presented += 1
            return true
        }
    }

    func takePresentedCount() -> Int {
        locked {
            defer { presented = 0 }
            return presented
        }
    }

    func take() -> Frame? {
        locked {
            guard let r = ready else { return nil }
            ready = nil
            showing = r
            return frames[r]
        }
    }

    private func locked<T>(_ body: () -> T) -> T {
        os_unfair_lock_lock(&lock)
        defer { os_unfair_lock_unlock(&lock) }
        return body()
    }
}

enum DisplayBackend {
    static let screen = Screen()

    static func make() -> krun_display_backend {
        var backend = krun_display_backend()
        backend.features = UInt64(KRUN_DISPLAY_FEATURE_BASIC_FRAMEBUFFER)
        backend.vtable.basic_framebuffer.configure_scanout = { _, id, _, _, width, height, format in
            guard id == 0 else { return KRUN_DISPLAY_ERR_INVALID_SCANOUT_ID }
            guard Renderer.layout(for: format) != nil else { return KRUN_DISPLAY_ERR_INVALID_PARAM }
            DisplayBackend.screen.configure(width: Int(width), height: Int(height), format: format)
            return 0
        }
        backend.vtable.basic_framebuffer.disable_scanout = { _, id in
            if id == 0 { DisplayBackend.screen.disable() }
            return 0
        }
        backend.vtable.basic_framebuffer.alloc_frame = { _, id, buffer, size in
            guard id == 0, let (frame, pixels, length) = DisplayBackend.screen.alloc() else { return KRUN_DISPLAY_ERR_OUT_OF_BUFFERS }
            buffer?.pointee = pixels.assumingMemoryBound(to: UInt8.self)
            size?.pointee = length
            return frame
        }
        backend.vtable.basic_framebuffer.present_frame = { _, id, frame, _ in
            id == 0 && DisplayBackend.screen.present(Int32(bitPattern: frame)) ? 0 : KRUN_DISPLAY_ERR_INVALID_PARAM
        }
        return backend
    }
}

func log(_ message: String) {
    FileHandle.standardError.write(Data("\(message)\n".utf8))
}
