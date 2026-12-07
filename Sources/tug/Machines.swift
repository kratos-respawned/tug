import Foundation
import Synchronization
import TugCore

enum Machines {
    static let usage = """
        tug machine create <name> [--image ubuntu:24.04] [--arch arm64|amd64] [--clock <time>]
               tug machine list [--json]
               tug machine info <name> [--json]
               tug machine start | stop | delete <name>
               tug machine shell <name> [-- <command>...]
        """

    static func run(_ arguments: [String]) async throws -> Bool {
        let json = arguments.last == "--json" && ["list", "info"].contains(arguments.first)
        let words = json ? Array(arguments.dropLast()) : arguments
        switch (words.first, words.count) {
        case ("create", 2...):
            guard let options = createOptions(words.dropFirst(2)) else { return false }
            try await create(words[1], options: options)
        case ("list", 1): try await list(json: json)
        case ("info", 2): try await info(words[1], json: json)
        case ("start", 2): _ = try await ask(.start(words[1]))
        case ("stop", 2): _ = try await ask(.stop(words[1]))
        case ("delete", 2): _ = try await ask(.delete(words[1]))
        case ("shell", 2): try await shell(words[1], command: [])
        case ("shell", 4...) where words[2] == "--": try await shell(words[1], command: Array(words[3...]))
        default: return false
        }
        return true
    }

    private static func createOptions(_ arguments: ArraySlice<String>) -> [String: String]? {
        var options = ["--image": "ubuntu:24.04", "--arch": "arm64"]
        var rest = arguments
        while let option = rest.popFirst() {
            guard ["--image", "--arch", "--clock"].contains(option), let value = rest.popFirst() else { return nil }
            options[option] = value
        }
        return options
    }

    private static func create(_ name: String, options: [String: String]) async throws {
        let image = options["--image"]!
        print("creating \(name) from \(image) for \(options["--arch"]!), which installs its init system and takes a minute or two")
        _ = try await ask(.create(name: name, image: image, arch: options["--arch"]!, user: NSUserName().lowercased(),
                                  clock: options["--clock"]))
        print("\(name) is running, open it with: tug machine shell \(name)")
    }

    private static func list(json: Bool) async throws {
        let machines = try await listed()
        if json { return try printJSON(machines) }
        guard !machines.isEmpty else { return print("no machines, create one with: tug machine create <name>") }
        let rows = [["NAME", "STATE", "IMAGE", "ARCH", "CLOCK", "MEMORY"]] + machines.map { machine in
            [machine.name, machine.state, machine.image, machine.arch, clock(of: machine), machine.memoryBytes.map(bytes) ?? ""]
        }
        let widths = rows[0].indices.map { column in rows.map { $0[column].count }.max()! + 2 }
        for row in rows {
            print(zip(row, widths).map { $0.padding(toLength: $1, withPad: " ", startingAt: 0) }.joined()
                .trimmingCharacters(in: .whitespaces))
        }
    }

    private static func info(_ name: String, json: Bool) async throws {
        let machine: MachineInfo
        do {
            guard let answer = try await ControlClient().machines(.info(name)).machine else { throw ControlError.unreadable }
            machine = answer
        } catch ControlError.notRunning {
            guard let known = KnownMachines.whileStopped().first(where: { $0.name == name }) else {
                throw Failure("no machine named \(name), see tug machine list")
            }
            machine = known
        }
        if json { return try printJSON(machine) }
        print("Name     \(machine.name)")
        print("State    \(machine.state)")
        print("Image    \(machine.image), \(machine.arch)")
        print("User     \(machine.user), with sudo")
        print("Clock    \(clock(of: machine))")
        if let memory = machine.memoryBytes { print("Memory   \(bytes(memory))") }
    }

    private static func clock(of machine: MachineInfo) -> String {
        guard machine.offsetSeconds != 0 || machine.clock != nil else { return "follows the Mac" }
        let setting = machine.clock.map { ", created with --clock \($0)" } ?? ""
        return "\(ClockText.time(Date(), offset: machine.offsetSeconds)) (\(ClockText.offset(machine.offsetSeconds))\(setting))"
    }

    private static func bytes(_ count: Int64) -> String {
        count.formatted(.byteCount(style: .memory))
    }

    private static func printJSON(_ value: some Encodable) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        print(String(decoding: try encoder.encode(value), as: UTF8.self))
    }

    // Listing never boots the VM: while it is down, the machines are the ones tugd last saw, all stopped.
    private static func listed() async throws -> [MachineInfo] {
        do {
            return try await ControlClient().machines(.list).machines ?? []
        } catch ControlError.notRunning {
            return KnownMachines.whileStopped()
        }
    }

    // A stopped Tug is started first, as any Docker command would start it.
    private static func ask(_ request: MachineRequest) async throws -> ControlReply {
        do {
            return try await ControlClient().machines(request)
        } catch ControlError.notRunning {
            _ = try await Lifecycle.ping()
            return try await ControlClient().machines(request)
        }
    }

    private static func shell(_ name: String, command: [String]) async throws {
        let terminal = isatty(0) == 1 && isatty(1) == 1
        let size = ShellSession.terminalSize()
        let request = MachineShell(name: name, command: command, directory: FileManager.default.currentDirectoryPath,
                                   terminal: terminal, columns: size.columns, rows: size.rows,
                                   term: ProcessInfo.processInfo.environment["TERM"] ?? "")
        let connection: Int32
        do {
            connection = try ControlClient().openShell(request)
        } catch ControlError.notRunning {
            _ = try await Lifecycle.ping()
            connection = try ControlClient().openShell(request)
        }
        exit(try ShellSession(connection: connection).run(terminal: terminal))
    }
}

// The terminal is raw while a shell runs, so every key reaches the machine, and window size changes follow it.
final class ShellSession: Sendable {
    private let connection: Int32
    private let sending = Mutex(())

    init(connection: Int32) {
        self.connection = connection
    }

    func run(terminal: Bool) throws -> Int32 {
        var saved = termios()
        if terminal {
            tcgetattr(0, &saved)
            var raw = saved
            cfmakeraw(&raw)
            tcsetattr(0, TCSAFLUSH, &raw)
        }
        defer {
            if terminal { tcsetattr(0, TCSAFLUSH, &saved) }
        }
        let resizes = terminal ? DispatchSource.makeSignalSource(signal: SIGWINCH, queue: .global()) : nil
        if let resizes {
            signal(SIGWINCH, SIG_IGN)
            resizes.setEventHandler { [self] in
                let size = Self.terminalSize()
                send(.windowSize, withUnsafeBytes(of: (size.columns.bigEndian, size.rows.bigEndian)) { Array($0) })
            }
            resizes.resume()
        }
        Thread.detachNewThread { [self] in forwardInput() }

        var header = [UInt8](repeating: 0, count: 5)
        while readAll(&header) {
            let length = Int(header[0]) << 24 | Int(header[1]) << 16 | Int(header[2]) << 8 | Int(header[3])
            var data = [UInt8](repeating: 0, count: max(length - 1, 0))
            guard length >= 1, readAll(&data) else { break }
            switch MachineFrame(byte: header[4]) {
            case .output: Self.writeAll(1, data)
            case .errorOutput: Self.writeAll(2, data)
            case .exitStatus where data.count == 4:
                return Int32(bitPattern: UInt32(data[0]) << 24 | UInt32(data[1]) << 16 | UInt32(data[2]) << 8 | UInt32(data[3]))
            case .failure: throw Failure(String(decoding: data, as: UTF8.self))
            default: continue
            }
        }
        throw Failure("the shell ended without an exit status")
    }

    static func terminalSize() -> (columns: UInt16, rows: UInt16) {
        var size = winsize()
        guard ioctl(1, TIOCGWINSZ, &size) == 0 else { return (80, 24) }
        return (size.ws_col, size.ws_row)
    }

    private func forwardInput() {
        var buffer = [UInt8](repeating: 0, count: 32 << 10)
        while true {
            let count = read(0, &buffer, buffer.count)
            if count < 0 && errno == EINTR { continue }
            guard count > 0 else { return send(.inputEnded, []) }
            send(.input, Array(buffer[..<count]))
        }
    }

    private func send(_ kind: MachineFrame, _ data: [UInt8]) {
        let length = UInt32(1 + data.count).bigEndian
        let frame = withUnsafeBytes(of: length) { Array($0) } + [kind.byte] + data
        _ = sending.withLock { _ in Self.writeAll(connection, frame) }
    }

    private func readAll(_ buffer: inout [UInt8]) -> Bool {
        var done = 0
        while done < buffer.count {
            let got = buffer.withUnsafeMutableBytes { read(connection, $0.baseAddress! + done, $0.count - done) }
            if got < 0 && errno == EINTR { continue }
            guard got > 0 else { return false }
            done += got
        }
        return true
    }

    @discardableResult
    private static func writeAll(_ descriptor: Int32, _ bytes: [UInt8]) -> Bool {
        var sent = 0
        while sent < bytes.count {
            let count = bytes.withUnsafeBytes { write(descriptor, $0.baseAddress! + sent, $0.count - sent) }
            if count < 0 && errno == EINTR { continue }
            guard count > 0 else { return false }
            sent += count
        }
        return true
    }
}
