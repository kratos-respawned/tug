import Foundation

public enum UnixSocket {
    public static func listen(at path: String) throws -> Int32 {
        unlink(path)
        let descriptor = socket(AF_UNIX, SOCK_STREAM, 0)
        guard withAddress(path, { bind(descriptor, $0, $1) }) == 0, Darwin.listen(descriptor, SOMAXCONN) == 0 else {
            let error = POSIXError.current
            close(descriptor)
            throw error
        }
        return descriptor
    }

    public static func connect(to path: String) throws -> Int32 {
        let descriptor = socket(AF_UNIX, SOCK_STREAM, 0)
        guard withAddress(path, { Darwin.connect(descriptor, $0, $1) }) == 0 else {
            let error = POSIXError.current
            close(descriptor)
            throw error
        }
        return descriptor
    }

    private static func withAddress(_ path: String, _ body: (UnsafePointer<sockaddr>, socklen_t) -> Int32) -> Int32 {
        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        withUnsafeMutableBytes(of: &address.sun_path) { $0.copyBytes(from: path.utf8.prefix($0.count - 1)) }
        return withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { body($0, socklen_t(MemoryLayout<sockaddr_un>.size)) }
        }
    }
}

extension POSIXError {
    public static var current: POSIXError { POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
}

// Blocking reads on a Dispatch thread, so Swift's cooperative threads never wait on a socket.
public struct SocketReader: Sendable {
    private let descriptor: Int32

    public init(_ descriptor: Int32) {
        self.descriptor = descriptor
    }

    // One byte at a time, so nothing after the line is consumed.
    public func line() async -> String? {
        await onDispatchThread { [descriptor] in
            var line = Data()
            var byte: UInt8 = 0
            while read(descriptor, &byte, 1) == 1 {
                if byte == UInt8(ascii: "\n") { return String(decoding: line, as: UTF8.self) }
                line.append(byte)
            }
            return line.isEmpty ? nil : String(decoding: line, as: UTF8.self)
        }
    }

    public func frame() async -> String? {
        await onDispatchThread { [descriptor] in
            func readExactly(_ count: Int) -> [UInt8]? {
                var bytes = [UInt8](repeating: 0, count: count)
                var done = 0
                while done < count {
                    let got = bytes.withUnsafeMutableBytes { read(descriptor, $0.baseAddress! + done, count - done) }
                    guard got > 0 else { return nil }
                    done += got
                }
                return bytes
            }
            guard let header = readExactly(4) else { return nil }
            let length = header.reduce(0) { $0 << 8 | Int($1) }
            return readExactly(length).map { String(decoding: $0, as: UTF8.self) }
        }
    }

    public func all() async -> String {
        await onDispatchThread { [descriptor] in
            var data = Data()
            var buffer = [UInt8](repeating: 0, count: 16384)
            while case let count = read(descriptor, &buffer, buffer.count), count > 0 {
                data.append(contentsOf: buffer[..<count])
            }
            return String(decoding: data, as: UTF8.self)
        }
    }

    private func onDispatchThread<Result: Sendable>(_ work: @escaping @Sendable () -> Result) async -> Result {
        await withCheckedContinuation { continuation in
            DispatchQueue.global().async { continuation.resume(returning: work()) }
        }
    }
}

// accept copies O_NONBLOCK from the listener, so each connection is set back to blocking.
public func makeAcceptSource(listener: Int32, handle: @escaping @Sendable (Int32) -> Void) -> any DispatchSourceRead {
    _ = fcntl(listener, F_SETFL, O_NONBLOCK)
    let source = DispatchSource.makeReadSource(fileDescriptor: listener, queue: .global())
    source.setEventHandler {
        while case let connection = accept(listener, nil, nil), connection >= 0 {
            _ = fcntl(connection, F_SETFL, fcntl(connection, F_GETFL) & ~O_NONBLOCK)
            handle(connection)
        }
    }
    return source
}
