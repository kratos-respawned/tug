import Foundation
import TugCore

enum Android {
    static let usage = """
        tug android start | stop | freeze | thaw [<name>]
               tug android delete <name>
               tug android list [--json]
               tug android shell [<name>] [-- <command>...]
               tug android push [<name>] <package> '<FCM HTTP v1 message JSON>'
               tug android open [<name>] <url>
        """

    static func run(_ arguments: [String]) async throws -> Bool {
        let named = { (index: Int) in arguments.count > index ? arguments[index] : AndroidRequest.defaultName }
        switch (arguments.first, arguments.count) {
        case ("start", 1...2): try await start(named(1))
        case ("stop", 1...2): _ = try await ask(.stop(named(1)))
        case ("freeze", 1...2): _ = try await ask(.freeze(named(1)))
        case ("thaw", 1...2): _ = try await ask(.thaw(named(1)))
        case ("delete", 2): try await delete(arguments[1])
        case ("list", 1): try await list(json: false)
        case ("list", 2) where arguments[1] == "--json": try await list(json: true)
        case ("push", 3): try await push(AndroidPush(name: AndroidRequest.defaultName, package: arguments[1], message: arguments[2]))
        case ("push", 4): try await push(AndroidPush(name: arguments[1], package: arguments[2], message: arguments[3]))
        case ("open", 2): try await view(AndroidRequest.defaultName, url: arguments[1])
        case ("open", 3): try await view(arguments[1], url: arguments[2])
        case ("shell", 1...2): try await shell(named(1), command: [])
        case ("shell", 3...) where arguments[1] == "--": try await shell(AndroidRequest.defaultName, command: Array(arguments[2...]))
        case ("shell", 4...) where arguments[2] == "--": try await shell(arguments[1], command: Array(arguments[3...]))
        default: return false
        }
        return true
    }

    private static func start(_ name: String) async throws {
        guard let android = try await ask(.start(name)).android else { throw ControlError.unreadable }
        guard android.adbPort != 0 else { return print("\(android.name) is \(android.state), with no adb: the Mac gave none of its ports") }
        print("\(android.name) is \(android.state), adb at \(android.adbAddress)")
        connectAdb(android)
    }

    private static func delete(_ name: String) async throws {
        let closed = try await ask(.delete(name)).notes ?? []
        print(closed.isEmpty ? "deleted \(name)" : "deleted \(name), closing \(closed.joined(separator: ", "))")
    }

    // Android Studio and adb then list the device without a step of the user's.
    private static func connectAdb(_ android: AndroidInfo) {
        let paths = (ProcessInfo.processInfo.environment["PATH"] ?? "").split(separator: ":")
        guard let adb = paths.map({ "\($0)/adb" }).first(where: { FileManager.default.isExecutableFile(atPath: $0) }) else { return }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: adb)
        process.arguments = ["connect", android.adbAddress]
        try? process.run()
        process.waitUntilExit()
    }

    private static func push(_ push: AndroidPush) async throws {
        guard (try? JSONSerialization.jsonObject(with: Data(push.message.utf8))) is [String: Any] else {
            throw ControlError.refused("the message is not a JSON object: \(push.message)")
        }
        try await ask(.push(push)).notes?.forEach { print($0) }
    }

    // The agent reads a request as words, so a URL must be one: spaces are sent as %20, as a browser would.
    private static func view(_ name: String, url: String) async throws {
        try await ask(.view(name: name, url: url.replacingOccurrences(of: " ", with: "%20"))).notes?.forEach { print($0) }
    }

    private static func list(json: Bool) async throws {
        let androids = try await ControlClient().android(.list).androids ?? []
        if json {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            return print(String(decoding: try encoder.encode(androids), as: UTF8.self))
        }
        guard !androids.isEmpty else { return print("no Android yet, start one with: tug android start") }
        for android in androids {
            let memory = android.memoryBytes.map { "  " + $0.formatted(.byteCount(style: .memory)) } ?? ""
            print("\(android.name)  \(android.state)  adb \(android.adbAddress)\(memory)")
        }
    }

    // A stopped Tug is started first, as any Docker command would start it.
    private static func ask(_ request: AndroidRequest) async throws -> ControlReply {
        do {
            return try await ControlClient().android(request)
        } catch ControlError.notRunning {
            _ = try await Lifecycle.ping()
            return try await ControlClient().android(request)
        }
    }

    private static func shell(_ name: String, command: [String]) async throws {
        let terminal = isatty(0) == 1 && isatty(1) == 1
        let size = ShellSession.terminalSize()
        let request = MachineShell(name: name, command: command, directory: "/", terminal: terminal, columns: size.columns,
                                   rows: size.rows, term: ProcessInfo.processInfo.environment["TERM"] ?? "")
        let connection: Int32
        do {
            connection = try ControlClient().openAndroidShell(request)
        } catch ControlError.notRunning {
            _ = try await Lifecycle.ping()
            connection = try ControlClient().openAndroidShell(request)
        }
        exit(try ShellSession(connection: connection).run(terminal: terminal))
    }
}
