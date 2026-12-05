import Foundation

// Framed both ways, because libkrun turns a half close from the Mac into a reset.
enum Relay {
    static let bufferSize = 256 << 10

    static func guestStaysUsable(afterRelaying client: Int32, through guest: Int32) -> Bool {
        let fromGuest = Result()
        Thread.detachNewThread {
            fromGuest.set(copyFromFrames(guest, to: client))
        }
        let toGuest = copyToFrames(from: client, to: guest)
        let fromGuestEnded = fromGuest.wait()
        close(client)
        return toGuest && fromGuestEnded
    }

    private static func copyToFrames(from client: Int32, to guest: Int32) -> Bool {
        let frame = UnsafeMutableRawBufferPointer.allocate(byteCount: 4 + bufferSize, alignment: 16)
        defer { frame.deallocate() }
        while true {
            var count = read(client, frame.baseAddress! + 4, bufferSize)
            if count < 0 && errno == EINTR { continue }
            count = max(count, 0)
            frame.storeBytes(of: UInt32(count).bigEndian, as: UInt32.self)
            guard writeAll(guest, UnsafeRawBufferPointer(rebasing: frame[..<(4 + count)])) else { return false }
            if count == 0 { return true }
        }
    }

    private static func copyFromFrames(_ guest: Int32, to client: Int32) -> Bool {
        let data = UnsafeMutableRawBufferPointer.allocate(byteCount: bufferSize, alignment: 16)
        defer { data.deallocate() }
        var clientTakesData = true
        var header: UInt32 = 0
        while readAll(guest, &header, 4) {
            let length = Int(UInt32(bigEndian: header))
            guard length > 0 else {
                shutdown(client, SHUT_WR)
                return true
            }
            guard length <= bufferSize, readAll(guest, data.baseAddress!, length) else { break }
            if clientTakesData && !writeAll(client, UnsafeRawBufferPointer(rebasing: data[..<length])) {
                clientTakesData = false
                shutdown(client, SHUT_RDWR)
            }
        }
        shutdown(client, SHUT_RDWR)
        return false
    }

    static func readAll(_ descriptor: Int32, _ buffer: UnsafeMutableRawPointer, _ count: Int) -> Bool {
        var done = 0
        while done < count {
            let got = read(descriptor, buffer + done, count - done)
            if got < 0 && errno == EINTR { continue }
            guard got > 0 else { return false }
            done += got
        }
        return true
    }

    static func writeAll(_ destination: Int32, _ bytes: UnsafeRawBufferPointer) -> Bool {
        var sent = 0
        while sent < bytes.count {
            let count = write(destination, bytes.baseAddress! + sent, bytes.count - sent)
            if count < 0 && errno == EINTR { continue }
            guard count > 0 else { return false }
            sent += count
        }
        return true
    }

    private final class Result: @unchecked Sendable {
        // Written once before `ready` is signalled, read only after it.
        private var value = false
        private let ready = DispatchSemaphore(value: 0)

        func set(_ value: Bool) {
            self.value = value
            ready.signal()
        }

        func wait() -> Bool {
            ready.wait()
            return value
        }
    }
}
