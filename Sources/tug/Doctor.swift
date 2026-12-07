import Foundation
import TugCore

struct Check: Encodable {
    enum Result: String, Encodable { case pass, fail, skip }

    let name: String
    let result: Result
    let detail: String
    var fix: String?

    static func pass(_ name: String, _ detail: String) -> Check { Check(name: name, result: .pass, detail: detail) }
    static func skip(_ name: String, _ detail: String) -> Check { Check(name: name, result: .skip, detail: detail) }
    static func fail(_ name: String, _ detail: String, fix: String) -> Check { Check(name: name, result: .fail, detail: detail, fix: fix) }
}

enum Doctor {
    static func run(json: Bool) async throws {
        let daemon = daemonPath
        let docker = dockerPath
        let engine = await ping()
        let checks = [
            system(), entitlement(daemon), launchAgent(), files(daemon), freeSpace(), dockerCLI(docker), context(docker),
            engine, ports(docker, engineAnswers: engine.result == .pass),
        ]
        let passed = !checks.contains { $0.result == .fail }
        if json {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
            print(String(decoding: try encoder.encode(Report(passed: passed, checks: checks)), as: UTF8.self))
        } else {
            for check in checks {
                print(check.result.rawValue + "  " + check.name.padding(toLength: 16, withPad: " ", startingAt: 0) + check.detail
                    + (check.fix.map { "; \($0)" } ?? ""))
            }
        }
        if !passed { exit(ExitCode.failed) }
    }

    private struct Report: Encodable {
        let passed: Bool
        let checks: [Check]
    }

    private static func system() -> Check {
        let version = ProcessInfo.processInfo.operatingSystemVersion
        let name = "macOS \(version.majorVersion).\(version.minorVersion).\(version.patchVersion)"
        guard version.majorVersion >= 26 else { return .fail("system", name, fix: "Tug needs macOS 26 or later") }
        guard number("hw.optional.arm64") == 1 else { return .fail("system", "\(name) on Intel", fix: "Tug needs a Mac with Apple silicon") }
        guard number("kern.hv_support") == 1 else {
            return .fail("system", "\(name), no hypervisor", fix: "run Tug on the Mac itself, not inside a VM")
        }
        return .pass("system", "\(name) on Apple silicon, hypervisor available")
    }

    private static func entitlement(_ daemon: URL) -> Check {
        let signature = (try? Tool.run("/usr/bin/codesign", ["-d", "--entitlements", "-", "--xml", daemon.path]).output) ?? ""
        let missing = ["com.apple.security.hypervisor", "com.apple.security.virtualization"].filter { !signature.contains($0) }
        guard missing.isEmpty else {
            return .fail("entitlements", "\(daemon.path) lacks \(missing.joined(separator: ", "))",
                         fix: "sign it with tugd.entitlements, as build.sh does")
        }
        return .pass("entitlements", "\(daemon.path) may use the hypervisor and vmnet")
    }

    private static func launchAgent() -> Check {
        guard Paths.isInstalledHome else { return .skip("launchd agent", "TUG_HOME is set, so tugd is started by hand") }
        guard let program = agentProgram else {
            return .fail("launchd agent", "\(Paths.launchAgent.path) is missing", fix: "run tug install")
        }
        guard FileManager.default.isExecutableFile(atPath: program) else {
            return .fail("launchd agent", "\(Paths.launchAgentLabel) runs \(program), which is missing", fix: "run tug install from the current build")
        }
        guard (try? Tool.run("/bin/launchctl", ["print", "gui/\(getuid())/\(Paths.launchAgentLabel)"]).status) == 0 else {
            return .fail("launchd agent", "\(Paths.launchAgentLabel) is not loaded", fix: "run tug install")
        }
        return .pass("launchd agent", "\(Paths.launchAgentLabel) is loaded and runs \(program)")
    }

    private static func files(_ daemon: URL) -> Check {
        let guestFiles = daemon.deletingLastPathComponent().appending(path: "../share/tug").standardized
        let missing = ["kernel", "rootfs.img"].map { guestFiles.appending(path: $0).path }.filter { !FileManager.default.fileExists(atPath: $0) }
        guard missing.isEmpty else {
            return .fail("files", "missing \(missing.joined(separator: ", "))", fix: "install Tug again from a complete build")
        }
        do {
            _ = try Settings.load()
        } catch {
            return .fail("files", "\(Paths.settings.path) cannot be read: \(error)", fix: "correct or delete it")
        }
        let dataDisk = (try? Paths.dataDisk.resourceValues(forKeys: [.totalFileAllocatedSizeKey]))?.totalFileAllocatedSize
        return .pass("files", "kernel and rootfs in \(guestFiles.path), "
            + (dataDisk.map { "data disk uses \(Int64($0).formatted(.byteCount(style: .file)))" } ?? "data disk is made on first start"))
    }

    private static func freeSpace() -> Check {
        let folder = FileManager.default.fileExists(atPath: Paths.home.path) ? Paths.home : URL.homeDirectory
        guard let free = (try? folder.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]))?.volumeAvailableCapacityForImportantUsage else {
            return .skip("disk space", "macOS did not report the free space")
        }
        let text = "\(free.formatted(.byteCount(style: .file))) free"
        guard free >= 5_000_000_000 else {
            return .fail("disk space", text, fix: "free space on the Mac's disk; images, containers and volumes live in \(Paths.dataDisk.path)")
        }
        return .pass("disk space", text)
    }

    private static func dockerCLI(_ docker: String?) -> Check {
        guard let docker else { return .fail("docker CLI", "no docker on PATH", fix: "install the docker CLI and put it on PATH") }
        return .pass("docker CLI", docker)
    }

    private static func context(_ docker: String?) -> Check {
        guard let docker else { return .skip("docker context", "needs the docker CLI") }
        let endpoint = "unix://\(Paths.dockerSocket.path)"
        let contexts = ((try? Tool.run(docker, ["context", "ls", "--format", "{{.Name}} {{.DockerEndpoint}}"]).output) ?? "")
            .split(separator: "\n").map { $0.split(separator: " ", maxSplits: 1).map(String.init) }.filter { $0.count == 2 }
        if Paths.isInstalledHome {
            guard let tug = contexts.first(where: { $0[0] == "tug" }) else {
                return .fail("docker context", "no docker context tug", fix: "run tug install")
            }
            guard tug[1] == endpoint else { return .fail("docker context", "tug points at \(tug[1])", fix: "run tug install") }
            return .pass("docker context", "tug points at \(endpoint)")
        }
        guard let own = contexts.first(where: { $0[1] == endpoint }) else {
            return .fail("docker context", "no docker context points at \(endpoint)", fix: "docker context create <name> --docker host=\(endpoint)")
        }
        return .pass("docker context", "\(own[0]) points at \(endpoint)")
    }

    private static func ping() async -> Check {
        let wasRunning = (try? UnixSocket.connect(to: Paths.controlSocket.path)).map { close($0) } != nil
        do {
            let took = try await Lifecycle.ping().formatted(.units(allowed: [.seconds, .milliseconds], fractionalPart: .show(length: 2)))
            guard wasRunning else { return .pass("engine", "answered /_ping in \(took), a cold start") }
            return .pass("engine", "answered /_ping in \(took), already running" + (lastBoot.map { "; last boot took \($0) s" } ?? ""))
        } catch let failure as Failure where failure.exitCode == ExitCode.unreachable {
            return .fail("engine", failure.description, fix: Paths.isInstalledHome ? "run tug install" : "start tugd with TUG_HOME=\(Paths.home.path)")
        } catch {
            return .fail("engine", "\(error)", fix: "read \(Paths.daemonLog.path) and \(Paths.consoleLog.path)")
        }
    }

    // A stopped container needs its published ports free at its next start; tugd itself holds those of running ones.
    private static func ports(_ docker: String?, engineAnswers: Bool) -> Check {
        guard let docker, engineAnswers else { return .skip("ports", "needs the docker CLI and the engine") }
        let host = ["-H", "unix://\(Paths.dockerSocket.path)"]
        let stopped = ((try? Tool.run(docker, host + ["ps", "-aq", "--filter", "status=created", "--filter", "status=exited"]).output) ?? "")
            .split(separator: "\n").map(String.init)
        let inspected = stopped.isEmpty ? "" : ((try? Tool.run(docker, host + ["inspect", "--format",
            "{{.Name}}{{range $port, $bindings := .HostConfig.PortBindings}}{{range $bindings}} {{.HostPort}}{{end}}{{end}}"] + stopped).output) ?? "")
        var wanted: [(container: String, port: UInt16)] = []
        for line in inspected.split(separator: "\n") where line.hasPrefix("/") {
            let words = line.split(separator: " ")
            wanted += words.dropFirst().compactMap { UInt16($0) }.map { (String(words[0].dropFirst()), $0) }
        }
        let taken = wanted.filter { !isFree($0.port) }
        guard taken.isEmpty else {
            let list = taken.map { "\($0.port) of \($0.container)\(holder(of: $0.port).map { " held by \($0)" } ?? "")" }
            return .fail("ports", "in use by another program: " + list.joined(separator: ", "),
                         fix: "stop what holds them (another Docker engine, perhaps), or publish other ports")
        }
        let published = wanted.count == 1 ? "the port a stopped container publishes is" : "the \(wanted.count) ports stopped containers publish are"
        return .pass("ports", wanted.isEmpty ? "no stopped container publishes a port" : "\(published) free")
    }

    private static func isFree(_ port: UInt16) -> Bool {
        let probe = socket(AF_INET, SOCK_STREAM, 0)
        defer { close(probe) }
        var address = sockaddr_in()
        address.sin_family = sa_family_t(AF_INET)
        address.sin_port = port.bigEndian
        address.sin_addr.s_addr = inet_addr("127.0.0.1")
        return withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(probe, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) }
        } == 0
    }

    private static func holder(of port: UInt16) -> String? {
        let output = (try? Tool.run("/usr/sbin/lsof", ["-nP", "-iTCP:\(port)", "-sTCP:LISTEN", "+c", "0", "-Fc"]).output) ?? ""
        return output.split(separator: "\n").first { $0.hasPrefix("c") }.map { String($0.dropFirst()) }
    }

    private static var lastBoot: String? {
        guard let log = try? FileHandle(forReadingFrom: Paths.daemonLog) else { return nil }
        defer { try? log.close() }
        let size = (try? log.seekToEnd()) ?? 0
        try? log.seek(toOffset: size > 65536 ? size - 65536 : 0)
        let tail = String(decoding: (try? log.readToEnd()) ?? Data(), as: UTF8.self)
        guard let line = tail.split(separator: "\n").last(where: { $0.contains("VM ready at") }) else { return nil }
        return line.split(separator: " ").dropLast().last.map(String.init)
    }

    private static var agentProgram: String? {
        guard let data = try? Data(contentsOf: Paths.launchAgent),
              let agent = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any]
        else { return nil }
        return (agent["ProgramArguments"] as? [String])?.first
    }

    private static var daemonPath: URL {
        if Paths.isInstalledHome, let program = agentProgram { return URL(filePath: program) }
        return Bundle.main.executableURL!.resolvingSymlinksInPath().deletingLastPathComponent().appending(path: "tugd")
    }

    private static var dockerPath: String? {
        (ProcessInfo.processInfo.environment["PATH"] ?? "").split(separator: ":")
            .map { "\($0)/docker" }.first { path in
                var isFolder: ObjCBool = false
                return FileManager.default.fileExists(atPath: path, isDirectory: &isFolder) && !isFolder.boolValue
                    && FileManager.default.isExecutableFile(atPath: path)
            }
    }

    private static func number(_ name: String) -> Int32 {
        var value: Int32 = 0
        var size = MemoryLayout<Int32>.size
        return sysctlbyname(name, &value, &size, nil, 0) == 0 ? value : 0
    }
}
