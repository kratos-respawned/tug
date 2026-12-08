import Foundation
import Synchronization
import TugCore

// Control connections that asked to watch; a watcher does not count as a Docker client, so it never holds the VM up.
final class Watchers: Sendable {
    private struct State {
        var hangups: [Int32: any DispatchSourceRead] = [:]
        var running: Int?
    }

    private let state = Mutex(State())

    // Writes never block: a watcher that stops reading is dropped rather than stalling the others.
    func add(_ connection: Int32) {
        _ = fcntl(connection, F_SETFL, fcntl(connection, F_GETFL) | O_NONBLOCK)
        let hangup = DispatchSource.makeReadSource(fileDescriptor: connection, queue: .global())
        hangup.setEventHandler { [weak self] in self?.drop([connection]) }
        hangup.setCancelHandler { close(connection) }
        let unreachable = state.withLock { state in
            state.hangups[connection] = hangup
            return state.running.map { Self.write(ControlReply(event: .running($0)).line, to: [connection]) } ?? []
        }
        hangup.resume()
        drop(unreachable)
    }

    func send(_ event: ControlEvent) {
        let line = ControlReply(event: event).line
        let unreachable = state.withLock { state in
            if case .running(let count) = event { state.running = count }
            return Self.write(line, to: Array(state.hangups.keys))
        }
        drop(unreachable)
    }

    // A watcher sends nothing after its request, so anything readable is its hangup.
    private func drop(_ connections: [Int32]) {
        let hangups = state.withLock { state in connections.compactMap { state.hangups.removeValue(forKey: $0) } }
        hangups.forEach { $0.cancel() }
    }

    private static func write(_ line: Data, to connections: [Int32]) -> [Int32] {
        connections.filter { connection in !line.withUnsafeBytes { Relay.writeAll(connection, $0) } }
    }
}
