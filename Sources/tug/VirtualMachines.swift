import CryptoKit
import Foundation
import TugCore

enum VirtualMachines {
    static let usage = """
        tug vm create <name> --iso <path or URL> [--sha256 <hash>] [--cpus 4] [--memory 4G] [--disk 64G]
               tug vm list [--json]
               tug vm open <name>
               tug vm start <name> [--headless]
               tug vm suspend <name>
               tug vm stop <name> [--force]
               tug vm delete <name>
               tug vm info <name> [--json]
        """

    struct Summary: Codable {
        var name: String
        var state: VMState
        var cpus: Int
        var memoryMiB: Int
        var diskBytes: Int
        var diskUsedBytes: Int
        var installer: String?
        var notShutDown: Bool
        var display: String?
        var guestTools: String?
        var folder: String
    }

    private static let options: [String: Set<String>] = [
        "create": ["--iso", "--sha256", "--cpus", "--memory", "--disk"], "list": ["--json"], "info": ["--json"],
        "start": ["--headless"], "stop": ["--force"],
    ]

    static func run(_ arguments: [String]) async throws -> Bool {
        let options = Options(arguments)
        guard let command = options.command, options.given.isSubset(of: Self.options[command] ?? []) else { return false }
        switch (command, options.names.count) {
        case ("create", 1):
            guard let iso = options.value("--iso") else { return false }
            try await create(options.names[0], iso: iso, sha256: options.value("--sha256"), cpus: options.value("--cpus"),
                             memory: options.value("--memory"), disk: options.value("--disk"))
        case ("list", 0): try list(json: options.flag("--json"))
        case ("info", 1): try info(VMStore.vm(named: options.names[0]), json: options.flag("--json"))
        case ("open", 1): try await open(VMStore.vm(named: options.names[0]), headless: false)
        case ("start", 1): try await open(VMStore.vm(named: options.names[0]), headless: options.flag("--headless"))
        case ("suspend", 1): try suspend(VMStore.vm(named: options.names[0]))
        case ("stop", 1): try await stop(VMStore.vm(named: options.names[0]), force: options.flag("--force"))
        case ("delete", 1):
            try VMStore.delete(VMStore.vm(named: options.names[0]))
            print("deleted \(options.names[0])")
        default: return false
        }
        return true
    }

    private static func create(_ name: String, iso: String, sha256: String?, cpus: String?, memory: String?, disk: String?) async throws {
        guard VMStore.isValid(name) else { throw Failure("a VM name is letters, digits, dots, dashes and underscores", exitCode: ExitCode.wrongUsage) }
        guard (try? VMStore.vm(named: name)) == nil else { throw Failure("a VM named \(name) already exists") }
        let cpuCount = try cpus.map { try number($0, as: "--cpus") } ?? 4
        guard (1...ProcessInfo.processInfo.activeProcessorCount).contains(cpuCount) else {
            throw Failure("--cpus must be between 1 and \(ProcessInfo.processInfo.activeProcessorCount)", exitCode: ExitCode.wrongUsage)
        }
        let memoryBytes = try memory.map { try size($0, as: "--memory") } ?? 4 << 30
        guard memoryBytes >= 2 << 30, memoryBytes <= ProcessInfo.processInfo.physicalMemory / 4 * 3 else {
            throw Failure("--memory must be between 2G and three quarters of the Mac's memory", exitCode: ExitCode.wrongUsage)
        }
        let diskBytes = try disk.map { try size($0, as: "--disk") } ?? 64 << 30
        guard diskBytes >= 16 << 30 else { throw Failure("--disk must be at least 16G", exitCode: ExitCode.wrongUsage) }

        let vm = VMStore.newVM(named: name)
        let remote = URL(string: iso).flatMap { ["http", "https"].contains($0.scheme) ? $0 : nil }
        let installer = remote == nil ? URL(filePath: iso).standardizedFileURL : vm.downloadedInstaller
        if remote == nil, !FileManager.default.fileExists(atPath: installer.path) { throw Failure("no file at \(installer.path)") }
        let settings = VMSettings(cpus: cpuCount, memoryMiB: Int(memoryBytes >> 20), installer: installer.path, macAddress: VMStore.randomMACAddress())
        try vm.create(settings, diskBytes: diskBytes)
        do {
            if let remote { try await download(remote, to: installer) }
            if let sha256 { try check(installer, sha256: sha256) }
        } catch {
            try? FileManager.default.removeItem(at: vm.folder)
            throw error
        }
        print("created \(name), open it with tug vm open \(name)")
    }

    private static func list(json: Bool) throws {
        let summaries = try VMStore.all().map(summary)
        if json { return try printJSON(summaries) }
        guard !summaries.isEmpty else { return print("no VMs, make one with tug vm create") }
        let width = max(summaries.map(\.name.count).max() ?? 0, 4) + 2
        print(["NAME".padding(toLength: width, withPad: " ", startingAt: 0), "STATE       CPUS  MEMORY   DISK"].joined())
        for vm in summaries {
            let state = vm.notShutDown ? "crashed" : vm.state.rawValue
            print(vm.name.padding(toLength: width, withPad: " ", startingAt: 0) + state.padding(toLength: 12, withPad: " ", startingAt: 0)
                + "\(vm.cpus)".padding(toLength: 6, withPad: " ", startingAt: 0)
                + bytes(vm.memoryMiB << 20).padding(toLength: 9, withPad: " ", startingAt: 0)
                + "\(bytes(vm.diskUsedBytes)) of \(bytes(vm.diskBytes))")
        }
    }

    private static func info(_ vm: DesktopVM, json: Bool) throws {
        let summary = try summary(vm)
        if json { return try printJSON(summary) }
        print("Name        \(summary.name)")
        print("State       \(summary.state.rawValue)\(summary.notShutDown ? ", was not shut down, starts with a cold boot" : "")")
        if let display = summary.display { print("Display     \(display)") }
        if summary.state == .running { print("Guest tools \(summary.guestTools.map { "connected, version \($0)" } ?? "not connected")") }
        print("CPUs        \(summary.cpus)")
        print("Memory      \(bytes(summary.memoryMiB << 20))")
        print("Disk        \(bytes(summary.diskUsedBytes)) used of \(bytes(summary.diskBytes))")
        if let installer = summary.installer { print("Installer   \(installer)") }
        print("Folder      \(summary.folder)")
    }

    private static func open(_ vm: DesktopVM, headless: Bool) async throws {
        if vm.isRunning {
            if !headless { _ = try vm.ask(.show) }
            return print("\(vm.name) is already running")
        }
        if vm.wasNotShutDown { print("\(vm.name) was not shut down last time, so it starts with a cold boot") }
        let app = Bundle.main.executableURL!.resolvingSymlinksInPath().deletingLastPathComponent().appending(path: "../Tug VM.app").standardizedFileURL
        guard FileManager.default.fileExists(atPath: app.path) else { throw Failure("no Tug VM.app at \(app.path), run ./build.sh") }
        try? FileManager.default.removeItem(at: vm.helperLog)
        let launch = Process()
        launch.executableURL = URL(filePath: "/usr/bin/open")
        launch.arguments = ["-n", app.path, "--env", "TUG_HOME=\(Paths.home.path)", "--stderr", vm.helperLog.path, "--args", vm.name]
            + (headless ? ["--headless"] : [])
        try launch.run()
        launch.waitUntilExit()
        guard launch.terminationStatus == 0 else { throw Failure("macOS could not open \(app.path)") }

        let started = ContinuousClock.now
        while started.duration(to: .now) < .seconds(120) {
            if let reply = try? vm.ask(.info) {
                let took = started.duration(to: .now).formatted(.units(allowed: [.seconds, .milliseconds], width: .narrow))
                helperMessages(vm).forEach { print($0) }
                return print("\(vm.name) \(reply.resumed == true ? "resumed" : "started") in \(took), display \(reply.display ?? "none")")
            }
            if !vm.isRunning, started.duration(to: .now) > .seconds(2) { break }
            try await Task.sleep(for: .milliseconds(100))
        }
        throw Failure(helperMessages(vm).last ?? "\(vm.name) did not start, see \(vm.helperLog.path)")
    }

    private static func helperMessages(_ vm: DesktopVM) -> [String] {
        let log = (try? String(contentsOf: vm.helperLog, encoding: .utf8)) ?? ""
        return log.split(separator: "\n").filter { $0.hasPrefix("tugvm: ") }.map { String($0.dropFirst("tugvm: ".count)) }
    }

    private static func suspend(_ vm: DesktopVM) throws {
        let started = ContinuousClock.now
        _ = try vm.ask(.suspend, waitingUpTo: .seconds(120))
        print("suspended \(vm.name) in \(started.duration(to: .now).formatted(.units(allowed: [.seconds, .milliseconds], width: .narrow)))")
    }

    private static func stop(_ vm: DesktopVM, force: Bool) async throws {
        guard vm.isRunning else {
            guard vm.state == .suspended else { return print("\(vm.name) is stopped") }
            try FileManager.default.removeItem(at: vm.savedState)
            return print("stopped \(vm.name), its saved state is discarded")
        }
        _ = try vm.ask(.stop(force: force))
        let started = ContinuousClock.now
        while vm.isRunning {
            guard started.duration(to: .now) < .seconds(30) else { throw Failure("\(vm.name) did not stop, try tug vm stop \(vm.name) --force") }
            try await Task.sleep(for: .milliseconds(100))
        }
        print("stopped \(vm.name)")
    }

    private static func summary(_ vm: DesktopVM) throws -> Summary {
        let settings = try vm.settings()
        let disk = try vm.disk.resourceValues(forKeys: [.fileSizeKey, .totalFileAllocatedSizeKey])
        let running = vm.isRunning ? try? vm.ask(.info) : nil
        return Summary(name: vm.name, state: vm.state, cpus: settings.cpus, memoryMiB: settings.memoryMiB,
                       diskBytes: disk.fileSize ?? 0, diskUsedBytes: disk.totalFileAllocatedSize ?? 0,
                       installer: vm.needsInstaller ? settings.installer : nil, notShutDown: vm.wasNotShutDown,
                       display: running?.display, guestTools: running?.guestTools, folder: vm.folder.path)
    }

    private static func download(_ url: URL, to file: URL) async throws {
        print("downloading \(url.absoluteString)")
        let (downloaded, response) = try await URLSession.shared.download(from: url)
        guard let status = (response as? HTTPURLResponse)?.statusCode, status == 200 else {
            throw Failure("\(url.absoluteString) answered \((response as? HTTPURLResponse)?.statusCode ?? 0)")
        }
        try FileManager.default.moveItem(at: downloaded, to: file)
    }

    private static func check(_ file: URL, sha256 expected: String) throws {
        let handle = try FileHandle(forReadingFrom: file)
        defer { try? handle.close() }
        var hash = SHA256()
        while let chunk = try handle.read(upToCount: 8 << 20), !chunk.isEmpty { hash.update(data: chunk) }
        let actual = hash.finalize().map { String(format: "%02x", $0) }.joined()
        guard actual == expected.lowercased() else { throw Failure("\(file.lastPathComponent) has SHA-256 \(actual), not \(expected)") }
    }

    private static func number(_ text: String, as option: String) throws -> Int {
        guard let value = Int(text), value > 0 else { throw Failure("\(option) takes a whole number, not \(text)", exitCode: ExitCode.wrongUsage) }
        return value
    }

    private static func size(_ text: String, as option: String) throws -> UInt64 {
        let units: [Character: UInt64] = ["M": 1 << 20, "G": 1 << 30, "T": 1 << 40]
        guard let unit = text.last.flatMap({ units[Character($0.uppercased())] }), let value = UInt64(text.dropLast()), value > 0 else {
            throw Failure("\(option) takes a size like 4G or 512M, not \(text)", exitCode: ExitCode.wrongUsage)
        }
        return value * unit
    }

    private static func bytes(_ count: Int) -> String {
        Int64(count).formatted(.byteCount(style: .memory))
    }

    private static func printJSON(_ value: some Encodable) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        print(String(decoding: try encoder.encode(value), as: UTF8.self))
    }
}

// Options may come before or after the names, so `tug vm stop --force t1` and `tug vm stop t1 --force` both work.
private struct Options {
    let command: String?
    private(set) var names: [String] = []
    private var values: [String: String?] = [:]
    var given: Set<String> { Set(values.keys) }

    private static let valued: Set = ["--iso", "--sha256", "--cpus", "--memory", "--disk"]

    init(_ arguments: [String]) {
        command = arguments.first
        var rest = arguments.dropFirst().makeIterator()
        while let argument = rest.next() {
            if Self.valued.contains(argument) {
                values[argument] = rest.next()
            } else if argument.hasPrefix("--") {
                values[argument] = .some(nil)
            } else {
                names.append(argument)
            }
        }
    }

    func value(_ option: String) -> String? {
        values[option] ?? nil
    }

    func flag(_ option: String) -> Bool {
        values[option] != nil
    }
}
