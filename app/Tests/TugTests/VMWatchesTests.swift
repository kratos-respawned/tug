import Foundation
import Testing
@testable import Tug

struct VMWatchesTests {
    @Test func `after a burst of VM folders and helpers coming and going, each one left reports its change once`() async throws {
        let files = FileManager.default
        let root = files.temporaryDirectory.appending(path: "vm-watches-\(UUID().uuidString)")
        defer { try? files.removeItem(at: root) }
        let folders = (0..<5).map { root.appending(path: "vm\($0)") }
        var changes = 0
        let watches = VMWatches { changes += 1 }

        var helpers: [pid_t] = []
        for _ in 0..<300 {
            let folder = folders.randomElement()!
            switch Int.random(in: 0..<3) {
            case 0: try? files.removeItem(at: folder)
            case 1: try? files.createDirectory(at: folder, withIntermediateDirectories: true)
            default:
                try? files.removeItem(at: folder)
                try? files.createDirectory(at: folder, withIntermediateDirectories: true)
            }
            if Int.random(in: 0..<10) == 0 { helpers.append(try Self.helper(lasting: "0.05")) }
            watches.watch(folders: folders, processes: helpers.suffix(3))
            if Int.random(in: 0..<10) == 0 { try await Task.sleep(for: .milliseconds(5)) }
        }

        for folder in folders { try files.createDirectory(at: folder, withIntermediateDirectories: true) }
        watches.watch(folders: folders, processes: [])
        try await Task.sleep(for: .milliseconds(100))
        for folder in folders {
            changes = 0
            close(open(folder.appending(path: "config.json").path, O_CREAT | O_WRONLY, 0o644))
            try await Task.sleep(for: .milliseconds(100))
            #expect(changes == 1, "\(folder.lastPathComponent)")
        }
        changes = 0
        watches.watch(folders: folders, processes: [try Self.helper(lasting: "0.1")])
        try await Task.sleep(for: .milliseconds(500))
        #expect(changes == 1, "helper exit")
    }

    private static func helper(lasting seconds: String) throws -> pid_t {
        let helper = Process()
        helper.executableURL = URL(filePath: "/bin/sleep")
        helper.arguments = [seconds]
        try helper.run()
        return helper.processIdentifier
    }
}
