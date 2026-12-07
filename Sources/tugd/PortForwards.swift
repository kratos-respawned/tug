import Foundation
import Synchronization
import TugCore

struct PublishedPort: Hashable, Sendable, CustomStringConvertible {
    enum Transport: String, Sendable { case tcp, udp }

    let transport: Transport
    let address: String
    let port: UInt16

    init(transport: Transport, address: String, port: UInt16) {
        self.transport = transport
        self.address = address
        self.port = port
    }

    init?(request: String) {
        let words = request.split(separator: " ")
        guard words.count == 3, let transport = Transport(rawValue: String(words[0])), let port = UInt16(words[2]) else { return nil }
        self.init(transport: transport, address: String(words[1]), port: port)
    }

    var description: String { address.contains(":") ? "[\(address)]:\(port)" : "\(address):\(port)" }
}

struct PortError: Error, Equatable, CustomStringConvertible {
    let description: String
}

// On restart Docker can ask for the new proxy before the old one closes, so a port changes owner instead of closing.
final class PortForwards: Sendable {
    struct Lease: Sendable {
        let port: PublishedPort
        fileprivate let owner: Int
    }

    private struct Forward {
        let listener: any Listener
        var owner: Int
    }

    private let agent: GuestAgent
    private let state = Mutex<(forwards: [PublishedPort: Forward], nextOwner: Int)>(([:], 0))

    init(agent: GuestAgent) {
        self.agent = agent
    }

    var openPorts: [PublishedPort] {
        state.withLock { Array($0.forwards.keys) }
    }

    func open(_ port: PublishedPort) throws(PortError) -> Lease {
        try state.withLock { state throws(PortError) in
            state.nextOwner += 1
            let owner = state.nextOwner
            if state.forwards[port] != nil {
                state.forwards[port]!.owner = owner
            } else {
                state.forwards[port] = Forward(listener: try listen(on: port), owner: owner)
            }
            return Lease(port: port, owner: owner)
        }
    }

    func close(_ lease: Lease) async {
        let closed = state.withLock { state -> (any Listener)? in
            guard let forward = state.forwards[lease.port], forward.owner == lease.owner else { return nil }
            state.forwards[lease.port] = nil
            return forward.listener
        }
        await closed?.stop()
    }

    private func listen(on port: PublishedPort) throws(PortError) -> any Listener {
        let local: SocketAddress
        do {
            local = try SocketAddress(host: port.address, port: port.port)
        } catch {
            throw PortError(description: "Bind for \(port) failed: \(error)")
        }
        let type = port.transport == .tcp ? SOCK_STREAM : SOCK_DGRAM
        let descriptor = socket(local.family, type, 0)
        var on: Int32 = 1
        setsockopt(descriptor, SOL_SOCKET, SO_REUSEADDR, &on, socklen_t(MemoryLayout<Int32>.size))
        if local.family == AF_INET6 {
            setsockopt(descriptor, IPPROTO_IPV6, IPV6_V6ONLY, &on, socklen_t(MemoryLayout<Int32>.size))
        }
        guard local.withPointer({ bind(descriptor, $0, $1) }) == 0, type == SOCK_DGRAM || Darwin.listen(descriptor, SOMAXCONN) == 0 else {
            let reason = errno == EADDRINUSE ? "port is already allocated" : String(cString: strerror(errno))
            Darwin.close(descriptor)
            throw PortError(description: "Bind for \(port) failed: \(reason)")
        }
        return port.transport == .tcp
            ? TCPForward(listener: descriptor, port: port, agent: agent)
            : UDPForward(listener: descriptor, port: port, agent: agent)
    }
}

protocol Listener: Sendable {
    func stop() async
}

private final class TCPForward: Listener {
    private let incoming: any DispatchSourceRead
    private let listener: Int32

    init(listener: Int32, port: PublishedPort, agent: GuestAgent) {
        self.listener = listener
        incoming = makeAcceptSource(listener: listener) { client in
            var on: Int32 = 1
            setsockopt(client, IPPROTO_TCP, TCP_NODELAY, &on, socklen_t(MemoryLayout<Int32>.size))
            setsockopt(client, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size))
            // macOS loses the reset of a client that aborts while its data is still arriving. A probe finds the client gone.
            var quietSecondsBeforeProbe: Int32 = 1
            setsockopt(client, SOL_SOCKET, SO_KEEPALIVE, &on, socklen_t(MemoryLayout<Int32>.size))
            setsockopt(client, IPPROTO_TCP, TCP_KEEPALIVE, &quietSecondsBeforeProbe, socklen_t(MemoryLayout<Int32>.size))
            Thread.detachNewThread { agent.relay(client, to: port) }
        }
        incoming.resume()
    }

    func stop() async {
        await withCheckedContinuation { continuation in
            incoming.setCancelHandler { [listener] in
                Darwin.close(listener)
                continuation.resume()
            }
            incoming.cancel()
        }
    }
}

// One VM connection per client address, so replies find their way back.
private final class UDPForward: Listener, @unchecked Sendable {
    // Everything below is touched only on `queue`.
    private let queue = DispatchQueue(label: "udp forward")
    private let listener: Int32
    private let port: PublishedPort
    private let agent: GuestAgent
    private var incoming: (any DispatchSourceRead)?
    private var sessions: [Data: Session] = [:]

    private struct Session {
        let guest: Int32
        let expiry: any DispatchSourceTimer
    }

    private static let idleLimit = DispatchTimeInterval.seconds(60)

    init(listener: Int32, port: PublishedPort, agent: GuestAgent) {
        self.listener = listener
        self.port = port
        self.agent = agent
        queue.sync {
            let incoming = DispatchSource.makeReadSource(fileDescriptor: listener, queue: queue)
            incoming.setEventHandler { [unowned self] in receive() }
            incoming.resume()
            self.incoming = incoming
        }
    }

    func stop() async {
        await withCheckedContinuation { continuation in
            queue.async { [self] in
                for client in sessions.keys { end(client) }
                incoming?.setCancelHandler { [listener] in
                    Darwin.close(listener)
                    continuation.resume()
                }
                incoming?.cancel()
            }
        }
    }

    private func receive() {
        var frame = [UInt8](repeating: 0, count: 4 + 65536)
        var client = sockaddr_storage()
        var clientLength = socklen_t(MemoryLayout<sockaddr_storage>.size)
        let count = frame.withUnsafeMutableBytes { frame in
            withUnsafeMutablePointer(to: &client) {
                $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { recvfrom(listener, frame.baseAddress! + 4, 65536, 0, $0, &clientLength) }
            }
        }
        guard count >= 0 else { return }
        let key = withUnsafeBytes(of: &client) { Data($0.prefix(Int(clientLength))) }
        guard let session = sessions[key] ?? startSession(for: key) else { return }
        session.expiry.schedule(deadline: .now() + Self.idleLimit)
        frame.withUnsafeMutableBytes { $0.storeBytes(of: UInt32(count).bigEndian, as: UInt32.self) }
        _ = write(session.guest, frame, 4 + count)
    }

    private func startSession(for client: Data) -> Session? {
        guard let guest = try? agent.datagrams(to: port) else { return nil }
        let expiry = DispatchSource.makeTimerSource(queue: queue)
        expiry.setEventHandler { [unowned self] in end(client) }
        expiry.schedule(deadline: .now() + Self.idleLimit)
        expiry.resume()
        Thread.detachNewThread { [listener] in
            Self.sendReplies(from: guest, to: client, through: listener)
        }
        let session = Session(guest: guest, expiry: expiry)
        sessions[client] = session
        return session
    }

    private static func sendReplies(from guest: Int32, to client: Data, through listener: Int32) {
        var datagram = [UInt8](repeating: 0, count: 65536)
        while true {
            var header: UInt32 = 0
            guard Relay.readAll(guest, &header, 4) else { break }
            let length = Int(UInt32(bigEndian: header))
            guard length <= datagram.count, datagram.withUnsafeMutableBytes({ Relay.readAll(guest, $0.baseAddress!, length) }) else { break }
            client.withUnsafeBytes {
                _ = sendto(listener, datagram, length, 0, $0.baseAddress!.assumingMemoryBound(to: sockaddr.self), socklen_t(client.count))
            }
        }
        Darwin.close(guest)
    }

    private func end(_ client: Data) {
        guard let session = sessions.removeValue(forKey: client) else { return }
        session.expiry.cancel()
        shutdown(session.guest, SHUT_RDWR)
    }
}

struct SocketAddress: Sendable {
    private let storage: Data
    let family: Int32

    init(host: String, port: UInt16) throws(PortError) {
        if host.contains(":") {
            var address = sockaddr_in6()
            address.sin6_len = UInt8(MemoryLayout<sockaddr_in6>.size)
            address.sin6_family = sa_family_t(AF_INET6)
            address.sin6_port = port.bigEndian
            guard inet_pton(AF_INET6, host, &address.sin6_addr) == 1 else { throw PortError(description: "\(host) is not an address") }
            storage = withUnsafeBytes(of: &address) { Data($0) }
            family = AF_INET6
        } else {
            var address = sockaddr_in()
            address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
            address.sin_family = sa_family_t(AF_INET)
            address.sin_port = port.bigEndian
            guard inet_pton(AF_INET, host, &address.sin_addr) == 1 else { throw PortError(description: "\(host) is not an address") }
            storage = withUnsafeBytes(of: &address) { Data($0) }
            family = AF_INET
        }
    }

    func withPointer<Result>(_ body: (UnsafePointer<sockaddr>, socklen_t) -> Result) -> Result {
        storage.withUnsafeBytes { body($0.baseAddress!.assumingMemoryBound(to: sockaddr.self), socklen_t(storage.count)) }
    }
}
