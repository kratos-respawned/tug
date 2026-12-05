import Foundation
import TugCore

enum Installation {
    static func install() throws {
        let daemon = URL(filePath: CommandLine.arguments[0]).resolvingSymlinksInPath().deletingLastPathComponent().appending(path: "tugd")
        guard FileManager.default.isExecutableFile(atPath: daemon.path) else { throw Failure("no tugd next to tug at \(daemon.path)") }
        try FileManager.default.createDirectory(at: Paths.home, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: Paths.launchAgent.deletingLastPathComponent(), withIntermediateDirectories: true)

        if FileManager.default.fileExists(atPath: Paths.launchAgent.path) {
            _ = try run("/bin/launchctl", "bootout", "\(domain)/\(Paths.launchAgentLabel)")
        }
        let agent: [String: Any] = [
            "Label": Paths.launchAgentLabel,
            "ProgramArguments": [daemon.path],
            "Sockets": ["Docker": ["SockPathName": Paths.dockerSocket.path, "SockPathMode": 0o600]],
            "StandardErrorPath": Paths.daemonLog.path,
            // launchd waits 10 s between starts by default; a VM that stopped while idle must come back at once.
            "ThrottleInterval": 1,
            // Other process types let macOS coalesce timers, so a guest's 1 ms sleep took 5 ms and every container start doubled.
            "ProcessType": "Interactive",
        ]
        let plist = try PropertyListSerialization.data(fromPropertyList: agent, format: .xml, options: 0)
        try plist.write(to: Paths.launchAgent)
        unlink(Paths.dockerSocket.path)
        try check(run("/bin/launchctl", "bootstrap", domain, Paths.launchAgent.path), "launchctl bootstrap")
        for _ in 0..<100 where !FileManager.default.fileExists(atPath: Paths.dockerSocket.path) { usleep(20_000) }
        print("launchd agent \(Paths.launchAgentLabel) listens on \(Paths.dockerSocket.path)")

        let endpoint = "host=unix://\(Paths.dockerSocket.path)"
        let exists = try run("/usr/bin/env", "docker", "context", "inspect", "tug").status == 0
        try check(run("/usr/bin/env", "docker", "context", exists ? "update" : "create", "tug", "--description", "Tug", "--docker", endpoint), "docker context")
        print("docker context tug, use it with DOCKER_CONTEXT=tug or docker --context tug")
    }

    static func uninstall() throws {
        if FileManager.default.fileExists(atPath: Paths.launchAgent.path) {
            // bootout sends tugd SIGTERM, which stops the VM cleanly.
            _ = try run("/bin/launchctl", "bootout", "\(domain)/\(Paths.launchAgentLabel)")
            try FileManager.default.removeItem(at: Paths.launchAgent)
            print("removed launchd agent \(Paths.launchAgentLabel)")
        }
        unlink(Paths.dockerSocket.path)
        if try run("/usr/bin/env", "docker", "context", "inspect", "tug").status == 0 {
            try check(run("/usr/bin/env", "docker", "context", "rm", "tug"), "docker context rm")
            print("removed docker context tug")
        }
        print("kept \(Paths.home.path), which holds the images, containers and volumes; delete it to remove them")
    }

    private static var domain: String { "gui/\(getuid())" }

    private static func run(_ tool: String, _ arguments: String...) throws -> (status: Int32, output: String) {
        let process = Process()
        let output = Pipe()
        process.executableURL = URL(filePath: tool)
        process.arguments = arguments
        // A DOCKER_CONTEXT=tug in the caller's shell would make docker treat tug as the current context.
        process.environment = ProcessInfo.processInfo.environment.filter { $0.key != "DOCKER_CONTEXT" && $0.key != "DOCKER_HOST" }
        process.standardOutput = output
        process.standardError = output
        try process.run()
        let text = String(decoding: output.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        process.waitUntilExit()
        return (process.terminationStatus, text)
    }

    private static func check(_ result: (status: Int32, output: String), _ step: String) throws {
        guard result.status == 0 else { throw Failure("\(step) failed: \(result.output.trimmingCharacters(in: .whitespacesAndNewlines))") }
    }
}
