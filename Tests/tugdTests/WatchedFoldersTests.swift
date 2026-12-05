import Foundation
import Testing
@testable import tugd

struct WatchedFoldersTests {
    private static func folders(_ sources: [String], files: Set<String> = [], links: [String: String] = [:]) -> WatchedFolders {
        WatchedFolders(mounted: sources) { path in
            let real = links[path] ?? path
            return (real, !files.contains(real))
        }
    }

    @Test func `nested and repeated mounts share the outermost watch`() {
        let watched = Self.folders(["/Users/me/app/src", "/Users/me/app", "/Users/me/app", "/Users/me/app-two"])
        #expect(watched.roots == ["/Users/me/app", "/Users/me/app-two"])
        #expect(watched.contains("/Users/me/app/src/index.ts"))
        #expect(watched.contains("/Users/me/app-two/x"))
        #expect(!watched.contains("/Users/me/app-three/x"))
    }

    @Test func `a single file mount watches its folder but forwards only that file`() {
        let watched = Self.folders(["/Users/me/conf/app.env"], files: ["/Users/me/conf/app.env"])
        #expect(watched.roots == ["/Users/me/conf"])
        #expect(watched.contains("/Users/me/conf/app.env"))
        #expect(!watched.contains("/Users/me/conf/other.env"))
        #expect(!watched.contains("/Users/me/conf/app.env.swp"))
    }

    @Test func `a file mount inside a mounted folder adds nothing`() {
        let watched = Self.folders(["/Users/me/app", "/Users/me/app/.env"], files: ["/Users/me/app/.env"])
        #expect(watched.roots == ["/Users/me/app"])
        #expect(watched.contains("/Users/me/app/other"))
    }

    @Test func `a symlinked folder is watched where it really is`() {
        let watched = Self.folders(["/Users/me/link"], links: ["/Users/me/link": "/Users/me/real"])
        #expect(watched.roots == ["/Users/me/real"])
        #expect(watched.contains("/Users/me/real/a.txt"))
        #expect(!watched.contains("/Users/me/link/a.txt"))
    }

    @Test func `folders outside the share, the share itself and missing folders are not watched`() {
        let watched = WatchedFolders(mounted: ["/private/tmp/x", "/Users", "/Users/me/gone", "/Users/me/link-out"]) { path in
            switch path {
            case "/Users/me/gone": nil
            case "/Users/me/link-out": ("/Volumes/disk/x", true)
            default: (path, true)
            }
        }
        #expect(watched.isEmpty)
    }

    @Test func `spaces and non-ASCII names match`() {
        let folder = "/Users/me/cafe\u{301} app"
        let watched = Self.folders([folder])
        #expect(watched.contains(folder + "/r\u{e9}sum\u{e9}.txt"))
        #expect(watched.contains(folder + "/my notes.md"))
        #expect(watched.contains(folder))
        #expect(!watched.contains("/Users/me/cafe\u{301}"))
        #expect(!watched.contains("/Users/me/cafe\u{301} app2/x"))
    }

    // FSEvents reports names as stored, so the folder must be watched under its stored name, not as typed.
    @Test func `real paths resolve symlinks and give names as stored on disk`() throws {
        let base = URL(filePath: #filePath).deletingLastPathComponent().appending(path: "../../bench/tmp/unit").standardized
        let real = base.appending(path: "real dir e\u{301}")
        let link = base.appending(path: "link")
        try? FileManager.default.removeItem(at: real)
        try? FileManager.default.removeItem(at: link)
        try FileManager.default.createDirectory(at: real, withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: real)
        let file = real.appending(path: "one.txt")
        try Data().write(to: file)

        let typed = base.appending(path: "real dir \u{e9}").path
        let watched = WatchedFolders(mounted: [link.path, typed + "/one.txt"])
        let stored = try #require(realpath(real.path, nil).map { String(cString: $0) })
        #expect(Array(watched.roots[0].utf8) == Array(stored.utf8))
        #expect(stored.utf8.contains(0xCC))
        #expect(watched.contains(stored + "/one.txt"))
    }
}
