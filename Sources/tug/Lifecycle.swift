import Foundation
import TugCore

enum Lifecycle {
    static func start() async throws {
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

    static func ping() async throws -> Duration {
        do {
            return try await ControlClient.wakeEngine()
        } catch ControlError.notRunning {
            throw Failure("nothing listens on \(Paths.dockerSocket.path)", exitCode: ExitCode.unreachable)
        } catch ControlError.refused(let reason) {
            throw Failure(reason)
        }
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
