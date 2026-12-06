import Foundation
import TugCore

enum Lifecycle {
    static func start() async throws {
        guard FileManager.default.fileExists(atPath: Paths.launchAgent.path) else {
            throw Failure("Tug is not installed, run tug install first")
        }
        let started = ContinuousClock.now
        guard let connection = try? UnixSocket.connect(to: Paths.dockerSocket.path) else {
            throw Failure("nothing listens on \(Paths.dockerSocket.path), run tug install again")
        }
        defer { close(connection) }
        let ping = Array("GET /_ping HTTP/1.1\r\nHost: docker\r\nConnection: close\r\n\r\n".utf8)
        _ = write(connection, ping, ping.count)
        let reply = await SocketReader(connection).all()
        guard reply.hasPrefix("HTTP/1.1 200") else {
            let body = reply.components(separatedBy: "\r\n\r\n").dropFirst().joined()
            let message = (try? JSONDecoder().decode([String: String].self, from: Data(body.utf8)))?["message"]
            throw Failure(message ?? "Docker did not answer: \(reply.prefix(80))")
        }
        print("Docker is ready (\(started.duration(to: .now).formatted(.units(allowed: [.seconds, .milliseconds]))))")
    }

    static func stop() async throws {
        do {
            try await ControlClient().stop()
            print("stopped")
        } catch ControlError.notRunning {
            print("Tug is not running")
        }
    }
}
