import Foundation
import Testing
@testable import tugd

struct SharedFoldersTests {
    private static func refused(binds: [String] = [], mounts: [[String: String]] = []) throws -> String? {
        let body = try JSONSerialization.data(withJSONObject: ["Image": "alpine", "HostConfig": ["Binds": binds, "Mounts": mounts]])
        return SharedFolders.refusal(inCreate: body)
    }

    @Test func `sources in places only a Mac has are refused when the Mac has them`() throws {
        let name = "tug-shared-folders-\(UUID().uuidString)"
        try FileManager.default.createDirectory(atPath: "/private/tmp/\(name)", withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(atPath: "/private/tmp/\(name)") }
        let temporary = FileManager.default.temporaryDirectory.path

        #expect(temporary.hasPrefix("/var/folders/"))
        for source in ["/tmp/\(name)", "/private/tmp/\(name)", temporary, "/Volumes", "/Applications"] {
            #expect(try Self.refused(binds: ["\(source):/x:ro"])?.contains("\(source) is on the Mac") == true)
        }
        #expect(try Self.refused(mounts: [["Type": "bind", "Source": "/tmp/\(name)", "Target": "/x"]]) != nil)
        #expect(try Self.refused(binds: ["/tmp/not-on-this-mac-\(name):/x"]) == nil)
    }

    @Test func `shared folders, volumes and the VM's own system paths still mount`() throws {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        #expect(try Self.refused(
            binds: ["\(home):/src", "data:/var/lib/postgresql/data", "/:/rootfs:ro", "/etc/ssl/certs:/etc/ssl/certs:ro",
                    "/etc/hosts:/etc/hosts:ro", "/usr/share/zoneinfo:/usr/share/zoneinfo:ro", "/var/lib/docker/volumes/x:/x",
                    "/var/run/docker.sock:/var/run/docker.sock", "/etc/localtime:/etc/localtime:ro", "/proc:/host/proc:ro"],
            mounts: [["Type": "volume", "Source": "cache", "Target": "/cache"], ["Type": "tmpfs", "Target": "/tmp"],
                     ["Type": "bind", "Source": home, "Target": "/home"]]
        ) == nil)
    }

    @Test func `the VM's own Tug sockets are refused, however the bind names them`() throws {
        for source in ["/run/tug", "/run/tug/gui", "/var/run/tug/gui/machines/dev", "/run/tug/gui.sock"] {
            #expect(try Self.refused(binds: ["\(source):/x"])?.contains("in the VM's /run/tug") == true)
            #expect(try Self.refused(mounts: [["Type": "bind", "Source": source, "Target": "/x"]]) != nil)
        }
        #expect(try Self.refused(binds: ["/run/tugboat:/x", "/run/docker.sock:/var/run/docker.sock", "/run:/hostrun"]) == nil)
    }
}
