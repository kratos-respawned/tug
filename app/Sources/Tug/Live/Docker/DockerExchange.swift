import Foundation
import TugCore

nonisolated enum DockerRoute: Sendable {
    // Through tugd's control socket: reads and watches that must neither wake the VM nor keep it up.
    case quiet
    // Docker's own socket, as the docker command uses it: what the user asked for, which wakes the VM and holds it up while it runs.
    case active

    func connect() throws -> Int32 {
        switch self {
        case .quiet: return try ControlClient().openDocker()
        case .active:
            do {
                return try UnixSocket.connect(to: Paths.dockerSocket.path)
            } catch {
                throw ControlError.notRunning
            }
        }
    }
}

// One request and its response on a connection of its own, read without blocking a thread.
nonisolated final class DockerExchange: @unchecked Sendable {
    // Everything below is touched only on `queue`.
    private let queue = DispatchQueue(label: "docker exchange")
    private let continuation: AsyncThrowingStream<ResponseReader.Part, any Error>.Continuation
    private var reader = ResponseReader()
    private var source: (any DispatchSourceRead)?
    private var isCancelled = false

    static func run(_ request: Data, on route: DockerRoute) -> AsyncThrowingStream<ResponseReader.Part, any Error> {
        AsyncThrowingStream { continuation in
            let exchange = DockerExchange(continuation: continuation)
            continuation.onTermination = { _ in exchange.queue.async { exchange.cancel() } }
            exchange.queue.async { exchange.start(request, on: route) }
        }
    }

    private init(continuation: AsyncThrowingStream<ResponseReader.Part, any Error>.Continuation) {
        self.continuation = continuation
    }

    private func start(_ request: Data, on route: DockerRoute) {
        guard !isCancelled else { return }
        let connection: Int32
        do {
            connection = try route.connect()
        } catch {
            return continuation.finish(throwing: error)
        }
        var noSignal: Int32 = 1
        setsockopt(connection, SOL_SOCKET, SO_NOSIGPIPE, &noSignal, socklen_t(MemoryLayout<Int32>.size))
        guard Self.writeAll(request, to: connection) else {
            close(connection)
            return continuation.finish(throwing: WireError.closedEarly)
        }
        _ = fcntl(connection, F_SETFL, fcntl(connection, F_GETFL) | O_NONBLOCK)
        let buffer = UnsafeMutableRawBufferPointer.allocate(byteCount: 64 << 10, alignment: 1)
        let source = DispatchSource.makeReadSource(fileDescriptor: connection, queue: queue)
        source.setEventHandler { self.readAvailable(connection, into: buffer) }
        source.setCancelHandler {
            close(connection)
            buffer.deallocate()
        }
        self.source = source
        source.resume()
    }

    private func readAvailable(_ connection: Int32, into buffer: UnsafeMutableRawBufferPointer) {
        do {
            while true {
                let count = read(connection, buffer.baseAddress, buffer.count)
                if count > 0 {
                    try deliver(reader.feed(Array(UnsafeRawBufferPointer(rebasing: buffer[..<count]))[...]))
                } else if count == 0 {
                    return try deliver(reader.finish())
                } else if errno == EINTR {
                    continue
                } else if errno == EAGAIN {
                    return
                } else {
                    throw POSIXError.current
                }
                if isCancelled { return }
            }
        } catch {
            continuation.finish(throwing: error)
            cancel()
        }
    }

    private func deliver(_ parts: [ResponseReader.Part]) {
        for part in parts {
            continuation.yield(part)
            if part == .end {
                continuation.finish()
                cancel()
            }
        }
    }

    private func cancel() {
        isCancelled = true
        source?.cancel()
        source = nil
    }

    private static func writeAll(_ data: Data, to connection: Int32) -> Bool {
        data.withUnsafeBytes { bytes in
            var sent = 0
            while sent < bytes.count {
                let count = write(connection, bytes.baseAddress! + sent, bytes.count - sent)
                if count < 0 && errno == EINTR { continue }
                guard count > 0 else { return false }
                sent += count
            }
            return true
        }
    }
}
