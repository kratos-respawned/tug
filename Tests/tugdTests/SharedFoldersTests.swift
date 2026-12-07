import Foundation
import Testing
@testable import tugd

struct SharedFoldersTests {
    private static func refused(binds: [String] = [], mounts: [[String: String]] = []) throws -> String? {
        let body = try JSONSerialization.data(withJSONObject: ["Image": "alpine", "HostConfig": ["Binds": binds, "Mounts": mounts]])
        return SharedFolders.unsharedSource(inCreate: body)
    }

    @Test func `Mac folders outside /Users are refused, under any of their names`() throws {
        let name = "tug-shared-folders-\(UUID().uuidString)"
        try FileManager.default.createDirectory(atPath: "/private/tmp/\(name)", withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(atPath: "/private/tmp/\(name)") }

        #expect(try Self.refused(binds: ["/tmp/\(name):/x"]) == "/tmp/\(name)")
        #expect(try Self.refused(binds: ["/private/tmp/\(name):/x:ro"]) == "/private/tmp/\(name)")
        #expect(try Self.refused(mounts: [["Type": "bind", "Source": "/tmp/\(name)", "Target": "/x"]]) == "/tmp/\(name)")
        #expect(try Self.refused(binds: [FileManager.default.temporaryDirectory.path + ":/x"]) != nil)
    }

    @Test func `shared folders, volumes and the VM's own paths still mount`() throws {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        #expect(home.hasPrefix("/Users/"))
        #expect(try Self.refused(
            binds: ["\(home):/src", "data:/var/lib/postgresql/data", "/var/run/docker.sock:/var/run/docker.sock",
                    "/etc/localtime:/etc/localtime:ro", "/proc:/host/proc:ro", "/not-on-the-mac:/x"],
            mounts: [["Type": "volume", "Source": "cache", "Target": "/cache"], ["Type": "tmpfs", "Target": "/tmp"],
                     ["Type": "bind", "Source": home, "Target": "/home"]]
        ) == nil)
    }
}
