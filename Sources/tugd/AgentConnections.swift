import Foundation
import Synchronization
import TugCore

// Kept between relays: libkrun's vsock bridge has a backlog of 5, keeps closed connections 5 s, and loses some under churn.
final class AgentConnections: Sendable {
    private let idle = Mutex<[Int32]>([])
    private static let keptIdle = 64

    func take() throws -> Int32 {
        if let connection = idle.withLock({ $0.popLast() }) { return connection }
        return try Self.open()
    }

    func giveBack(_ connection: Int32) {
        let kept = idle.withLock { idle in
            guard idle.count < Self.keptIdle else { return false }
            idle.append(connection)
            return true
        }
        if !kept { close(connection) }
    }

    static func open() throws -> Int32 {
        let deadline = ContinuousClock.now + .seconds(2)
        while true {
            do {
                let connection = try UnixSocket.connect(to: Paths.agentSocket.path)
                var on: Int32 = 1
                setsockopt(connection, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size))
                return connection
            } catch POSIXError.ECONNREFUSED where ContinuousClock.now < deadline {
                usleep(1000)
            } catch {
                throw AgentError.notReady
            }
        }
    }
}
