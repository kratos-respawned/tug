import Foundation
import TugCore

enum Apps {
    static let usage = """
        tug app run [--machine <name> | --container <name> | --image <image>] [--clock <time>] [--x11-scale mac|native] -- <command>...
               tug app list [--json]
               tug app windows [--json]
               tug app stop <session>
        """

    static func run(_ arguments: [String]) async throws -> Bool {
        switch (arguments.first, arguments.count) {
        case ("run", 3...):
            guard let launch = launch(Array(arguments.dropFirst())) else { return false }
            print(try await ask(.run(launch)).session?.id ?? "")
        case ("list", 1): list(json: false)
        case ("list", 2) where arguments[1] == "--json": list(json: true)
        case ("windows", 1): try await windows(json: false)
        case ("windows", 2) where arguments[1] == "--json": try await windows(json: true)
        case ("stop", 2): _ = try await ask(.stop(arguments[1]))
        default: return false
        }
        return true
    }

    private static func launch(_ arguments: [String]) -> AppLaunch? {
        guard let dash = arguments.firstIndex(of: "--"), dash + 1 < arguments.count else { return nil }
        var options: [String: String] = [:]
        var rest = arguments[..<dash]
        while let option = rest.popFirst() {
            guard ["--machine", "--container", "--image", "--clock", "--x11-scale"].contains(option), options[option] == nil, let value = rest.popFirst()
            else { return nil }
            options[option] = value
        }
        let targets = ["--machine", "--container", "--image"].filter { options[$0] != nil }
        guard targets.count == 1, options["--clock"] == nil || targets == ["--image"],
              options["--x11-scale"].map({ ["mac", "native"].contains($0) && targets == ["--machine"] }) ?? true
        else { return nil }
        let here = FileManager.default.currentDirectoryPath
        return AppLaunch(machine: options["--machine"], container: options["--container"], image: options["--image"],
                         command: Array(arguments[(dash + 1)...]), directory: here.hasPrefix("/Users/") ? here : nil,
                         clock: options["--clock"], user: options["--machine"] == nil ? nil : machineUserName, x11Scale: options["--x11-scale"])
    }

    private static func list(json: Bool) {
        let launchers = AppLauncher.installed()
        if json {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
            return print(String(decoding: try! encoder.encode(launchers), as: UTF8.self))
        }
        guard !launchers.isEmpty else { return print("no apps yet: apps installed in a machine get a launcher in \(Paths.appLaunchers.path)") }
        printTable([["APP", "MACHINE", "ID", "LAUNCHER"]] + launchers.map { [$0.name, $0.machine, $0.id, $0.path] })
    }

    private static func windows(json: Bool) async throws {
        let sessions = try await ask(.windows).sessions ?? []
        if json {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
            encoder.dateEncodingStrategy = .iso8601
            return print(String(decoding: try encoder.encode(sessions), as: UTF8.self))
        }
        guard !sessions.isEmpty else { return print("no app sessions, start one with: tug app run --machine <name> -- <command>") }
        var rows = [["SESSION", "APP", "IN", "WINDOW", "SIZE", "SCALE"]]
        for session in sessions {
            let place = session.machine.map { "machine \($0)" } ?? session.container.map { "container \($0)" } ?? ""
            let windows = session.windows.map { [$0.title, "\($0.width)x\($0.height)", "\($0.scale.formatted())"] }
            for window in windows.isEmpty ? [["", "", ""]] : windows {
                rows.append([session.id, session.name, place] + window)
            }
        }
        printTable(rows)
    }

    private static func printTable(_ rows: [[String]]) {
        let widths = rows[0].indices.map { column in rows.map { $0[column].count }.max()! + 2 }
        for row in rows {
            print(zip(row, widths).map { $0.padding(toLength: $1, withPad: " ", startingAt: 0) }.joined().trimmingCharacters(in: .whitespaces))
        }
    }

    // A stopped Tug is started first, as for machines.
    private static func ask(_ request: AppRequest) async throws -> ControlReply {
        do {
            return try await ControlClient().apps(request)
        } catch ControlError.notRunning {
            _ = try await Lifecycle.ping()
            return try await ControlClient().apps(request)
        }
    }
}
