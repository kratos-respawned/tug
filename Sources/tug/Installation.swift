import Foundation
import TugCore

enum Installation {
    static func install() throws {
        let daemon = Bundle.main.executableURL!.resolvingSymlinksInPath().deletingLastPathComponent().appending(path: "tugd")
        guard FileManager.default.isExecutableFile(atPath: daemon.path) else { throw Failure("no tugd next to tug at \(daemon.path)") }
        try FileManager.default.createDirectory(at: Paths.home, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: Paths.launchAgent.deletingLastPathComponent(), withIntermediateDirectories: true)

        if FileManager.default.fileExists(atPath: Paths.launchAgent.path) {
            try bootOut()
        }
        let agent: [String: Any] = [
            "Label": Paths.launchAgentLabel,
            "ProgramArguments": [daemon.path],
            "Sockets": ["Docker": ["SockPathName": Paths.dockerSocket.path, "SockPathMode": 0o600]],
            "StandardErrorPath": Paths.daemonLog.path,
            "EnvironmentVariables": Paths.isInstalledHome ? [:] : ["TUG_HOME": Paths.home.path],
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
        let context = Paths.dockerContext
        let exists = try run("/usr/bin/env", "docker", "context", "inspect", context).status == 0
        try check(run("/usr/bin/env", "docker", "context", exists ? "update" : "create", context, "--description", "Tug", "--docker", endpoint), "docker context")
        print("docker context \(context), use it with DOCKER_CONTEXT=\(context) or docker --context \(context)")
    }

    static func uninstall() throws {
        if FileManager.default.fileExists(atPath: Paths.launchAgent.path) {
            try bootOut()
            try FileManager.default.removeItem(at: Paths.launchAgent)
            print("removed launchd agent \(Paths.launchAgentLabel)")
        }
        unlink(Paths.dockerSocket.path)
        if FileManager.default.fileExists(atPath: Paths.appLaunchers.path) {
            try FileManager.default.removeItem(at: Paths.appLaunchers)
            print("removed the Linux app launchers in \(Paths.appLaunchers.path)")
        }
        if try run("/usr/bin/env", "docker", "context", "inspect", Paths.dockerContext).status == 0 {
            try check(run("/usr/bin/env", "docker", "context", "rm", Paths.dockerContext), "docker context rm")
            print("removed docker context \(Paths.dockerContext)")
        }
        print("kept \(Paths.home.path), which holds the images, containers and volumes; delete it to remove them")
    }

    private static var domain: String { "gui/\(getuid())" }

    // bootout sends tugd SIGTERM and returns while it still stops the VM, which takes up to a minute; until tugd
    // has exited, launchd answers a bootstrap of the label with an input/output error.
    private static func bootOut() throws {
        let service = "\(domain)/\(Paths.launchAgentLabel)"
        _ = try run("/bin/launchctl", "bootout", service)
        let deadline = Date.now.addingTimeInterval(90)
        while try run("/bin/launchctl", "print", service).status == 0 {
            guard Date.now < deadline else { throw Failure("launchd still runs \(Paths.launchAgentLabel) after 90 s") }
            usleep(100_000)
        }
    }

    private static func run(_ tool: String, _ arguments: String...) throws -> (status: Int32, output: String) {
        try Tool.run(tool, arguments)
    }

    private static func check(_ result: (status: Int32, output: String), _ step: String) throws {
        guard result.status == 0 else { throw Failure("\(step) failed: \(result.output.trimmingCharacters(in: .whitespacesAndNewlines))") }
    }
}
