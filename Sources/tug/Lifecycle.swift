import Foundation
import TugCore

enum Lifecycle {
    static func start() async throws {
        let took = try await wake()
        print("Docker is ready (\(took.formatted(.units(allowed: [.seconds, .milliseconds]))))")
    }

    // launchd starts tugd, and tugd the VM, for the first connection to the Docker socket.
    static func wake() async throws -> Duration {
        guard FileManager.default.fileExists(atPath: Paths.launchAgent.path) else {
            throw Failure("Tug is not installed, run tug install first", exitCode: ExitCode.unreachable)
        }
        let took: Duration
        do {
            took = try await ping()
        } catch let failure as Failure where failure.exitCode == ExitCode.unreachable {
            throw Failure("\(failure), run tug install again", exitCode: ExitCode.unreachable)
        }
        print("Docker is ready (\(took.formatted(.units(allowed: [.seconds, .milliseconds]))))")
    }

    // Wakes the VM through launchd when it is stopped, like any Docker client.
    static func ping() async throws -> Duration {
        let started = ContinuousClock.now
        guard let connection = try? UnixSocket.connect(to: Paths.dockerSocket.path) else {
            throw Failure("nothing listens on \(Paths.dockerSocket.path)", exitCode: ExitCode.unreachable)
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
        return started.duration(to: .now)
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
