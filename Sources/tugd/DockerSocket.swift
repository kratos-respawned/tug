import Foundation
import TugCore

final class DockerSocket {
    private let listeners: [Int32]
    private let fromLaunchd: Bool
    private var accepting: [any DispatchSourceRead] = []

    init() throws {
        let launchdSockets = try Self.launchdSockets()
        fromLaunchd = launchdSockets != nil
        if !fromLaunchd && Paths.isInstalledHome && FileManager.default.fileExists(atPath: Paths.launchAgent.path) {
            throw DockerSocketError.ownedByLaunchd
        }
        listeners = try launchdSockets ?? [UnixSocket.listen(at: Paths.dockerSocket.path)]
    }

    private init(launchdSockets: [Int32]) {
        fromLaunchd = true
        listeners = launchdSockets
    }

    static func fromLaunchd() -> DockerSocket? {
        (try? launchdSockets()).flatMap { $0 }.map { DockerSocket(launchdSockets: $0) }
    }

    // launchd also starts tugd once with no client when it sets up the socket, at login or install.
    var startedWithoutClient: Bool {
        guard fromLaunchd else { return false }
        var waiting = listeners.map { pollfd(fd: $0, events: Int16(POLLIN), revents: 0) }
        return poll(&waiting, nfds_t(waiting.count), 0) == 0
    }

    func startAccepting(agent: GuestAgent, idleStop: IdleStop) {
        accepting = listeners.map { listener in
            let source = makeAcceptSource(listener: listener) { client in
                idleStop.clientConnected()
                Thread.detachNewThread {
                    agent.relayToDocker(client)
                    idleStop.clientDisconnected()
                }
            }
            source.resume()
            return source
        }
    }

    // New clients wait in the queue; if tugd then exits, launchd starts it again for them.
    func stopAccepting() {
        accepting.forEach { $0.cancel() }
    }

    // Answering clients rather than leaving them queued keeps launchd from starting tugd again every second.
    func refuseClients(saying reason: String) {
        let body = (try? JSONEncoder().encode(["message": reason])) ?? Data()
        let head = Array("HTTP/1.1 500 Internal Server Error\r\nContent-Type: application/json\r\nContent-Length: \(body.count)\r\n\r\n".utf8)
        var waiting = listeners.map { pollfd(fd: $0, events: Int16(POLLIN), revents: 0) }
        for listener in listeners { _ = fcntl(listener, F_SETFL, fcntl(listener, F_GETFL) | O_NONBLOCK) }
        while poll(&waiting, nfds_t(waiting.count), 2000) > 0 {
            for listener in listeners {
                while case let client = accept(listener, nil, nil), client >= 0 {
                    _ = fcntl(client, F_SETFL, fcntl(client, F_GETFL) & ~O_NONBLOCK)
                    var timeout = timeval(tv_sec: 1, tv_usec: 0)
                    setsockopt(client, SOL_SOCKET, SO_RCVTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size))
                    while let request = Self.requestHead(client) {
                        let reply = request.hasPrefix("HEAD ") ? head : head + body
                        guard reply.withUnsafeBytes({ Relay.writeAll(client, $0) }),
                              !request.lowercased().contains("connection: close") else { break }
                    }
                    close(client)
                }
            }
        }
    }

    private static func requestHead(_ client: Int32) -> String? {
        var head: [UInt8] = []
        var byte: UInt8 = 0
        while head.count < 65536, read(client, &byte, 1) == 1 {
            head.append(byte)
            if head.suffix(4) == Array("\r\n\r\n".utf8) {
                return String(decoding: head, as: UTF8.self)
            }
        }
        return nil
    }

    private static func launchdSockets() throws -> [Int32]? {
        var descriptors: UnsafeMutablePointer<Int32>?
        var count = 0
        // launch.h declares the out pointer as non-optional; an optional pointer has the same layout.
        let result = withUnsafeMutablePointer(to: &descriptors) {
            $0.withMemoryRebound(to: UnsafeMutablePointer<Int32>.self, capacity: 1) { launch_activate_socket("Docker", $0, &count) }
        }
        guard result == 0, let descriptors else {
            if result == ESRCH { return nil }
            throw POSIXError(POSIXErrorCode(rawValue: result) ?? .EIO)
        }
        defer { free(descriptors) }
        return Array(UnsafeBufferPointer(start: descriptors, count: count))
    }
}

enum DockerSocketError: Error, CustomStringConvertible {
    case ownedByLaunchd

    var description: String { "launchd owns \(Paths.dockerSocket.path); use tug start, or tug uninstall to run tugd by hand" }
}
