import Foundation
import Synchronization
import TugCore

// A link is a TCP connection the VM opens to tugd over its network for one relayed connection that has
// moved 1 MiB. It is about four times as fast as vsock, which short connections keep because it answers sooner.
// The VM dials, because macOS lets a launchd agent accept from the VM network but not connect to it.
final class GuestLinks: Sendable {
    private let expected = Mutex<[String: ExpectedLink]>([:])
    private let key = (0..<4).map { _ in String(UInt64.random(in: .min ... .max), radix: 16) }.joined()
    private let incoming = Mutex<(any DispatchSourceRead)?>(nil)
    private static let nameLength = 16

    // The key keeps containers and other Mac processes, which can also reach this port, from posing as the VM.
    func listen(on gateway: String) throws(PortError) -> String {
        let local = try SocketAddress(host: gateway, port: 0)
        let listener = socket(AF_INET, SOCK_STREAM, 0)
        var bound = sockaddr_in()
        var length = socklen_t(MemoryLayout<sockaddr_in>.size)
        let named = withUnsafeMutablePointer(to: &bound) { bound in
            bound.withMemoryRebound(to: sockaddr.self, capacity: 1) { bound in
                local.withPointer { bind(listener, $0, $1) } == 0 && Darwin.listen(listener, SOMAXCONN) == 0 && getsockname(listener, bound, &length) == 0
            }
        }
        guard named else {
            close(listener)
            throw PortError(description: "cannot listen on \(gateway): \(String(cString: strerror(errno)))")
        }
        let source = makeAcceptSource(listener: listener) { [self] link in
            Thread.detachNewThread { self.hand(over: link) }
        }
        source.resume()
        incoming.withLock { $0 = source }
        return "\(gateway):\(UInt16(bigEndian: bound.sin_port)) \(key)"
    }

    func expect() -> (name: String, link: ExpectedLink) {
        let digits = String(UInt64.random(in: .min ... .max), radix: 16)
        let name = String(repeating: "0", count: Self.nameLength - digits.count) + digits
        let link = ExpectedLink()
        expected.withLock { $0[name] = link }
        return (name, link)
    }

    func forget(_ name: String) {
        expected.withLock { $0.removeValue(forKey: name) }?.close()
    }

    private func hand(over link: Int32) {
        var on: Int32 = 1
        setsockopt(link, IPPROTO_TCP, TCP_NODELAY, &on, socklen_t(MemoryLayout<Int32>.size))
        setsockopt(link, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size))
        var patience = timeval(tv_sec: 2, tv_usec: 0)
        setsockopt(link, SOL_SOCKET, SO_RCVTIMEO, &patience, socklen_t(MemoryLayout<timeval>.size))
        let hello = Array("\(key) ".utf8)
        var said = [UInt8](repeating: 0, count: hello.count + Self.nameLength + 1)
        guard Relay.readAll(link, &said, said.count), said.starts(with: hello),
              let waiting = expected.withLock({ $0[String(decoding: said[hello.count..<(said.count - 1)], as: UTF8.self)] })
        else {
            close(link)
            return
        }
        patience.tv_sec = 0
        setsockopt(link, SOL_SOCKET, SO_RCVTIMEO, &patience, socklen_t(MemoryLayout<timeval>.size))
        waiting.arrived(link)
    }
}

final class ExpectedLink: Sendable {
    private let state = Mutex<(link: Int32?, isClosed: Bool)>((nil, false))
    private let arrival = DispatchSemaphore(value: 0)

    var ifArrived: Int32? { state.withLock { $0.link } }

    // The VM says on vsock that it moved to the link only after dialling it, so the link is at most a moment behind.
    func awaited() -> Int32? {
        arrival.wait(timeout: .now() + .seconds(5)) == .success ? ifArrived : nil
    }

    fileprivate func arrived(_ link: Int32) {
        let kept = state.withLock { state in
            guard !state.isClosed else { return false }
            state.link = link
            return true
        }
        if kept { arrival.signal() } else { Darwin.close(link) }
    }

    fileprivate func close() {
        let link = state.withLock { state in
            state.isClosed = true
            return state.link
        }
        if let link { Darwin.close(link) }
    }
}
