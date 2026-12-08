import CoreServices
import Foundation
import Testing
@testable import tugd

struct MacChangesTests {
    private let folders = WatchedFolders(mounted: ["/Users/me/app"]) { ($0, true) }
    private static let created = UInt32(kFSEventStreamEventFlagItemCreated | kFSEventStreamEventFlagItemModified | kFSEventStreamEventFlagItemIsFile)
    private static let renamed = UInt32(kFSEventStreamEventFlagItemRenamed | kFSEventStreamEventFlagItemIsFile)
    private static let newFolder = UInt32(kFSEventStreamEventFlagItemCreated | kFSEventStreamEventFlagItemIsDir)

    private func entries(_ changes: [MacChange]) throws -> [String] {
        let batch = try #require(MacChanges.batch(changes, within: folders))
        let length = batch.prefix(4).reduce(0) { $0 << 8 | Int($1) }
        #expect(length == batch.count - 4)
        var rest = batch.dropFirst(4)
        var found: [String] = []
        while let flags = rest.first, let end = rest.dropFirst().firstIndex(of: 0) {
            found.append("\(flags) \(String(decoding: rest[(rest.startIndex + 1)..<end], as: UTF8.self))")
            rest = rest[(end + 1)...]
        }
        return found
    }

    // What FSEvents sent on this Mac for `printf c > tmp.swp; mv tmp.swp new.txt` over an existing new.txt.
    @Test func `save by rename becomes a move pair and the replaced file's event is folded in`() throws {
        #expect(try entries([
            MacChange(path: "/Users/me/app/tmp.swp", flags: Self.created | Self.renamed, fileID: 356),
            MacChange(path: "/Users/me/app/new.txt", flags: Self.renamed, fileID: 356),
            MacChange(path: "/Users/me/app/new.txt", flags: Self.created | Self.renamed, fileID: 354),
        ]) == ["2 /Users/me/app/tmp.swp", "4 /Users/me/app/new.txt"])
    }

    @Test func `a move out of the mounted folder keeps only the side that is inside`() throws {
        #expect(try entries([
            MacChange(path: "/Users/me/app/a.txt", flags: Self.renamed, fileID: 7),
            MacChange(path: "/Users/me/.Trash/a.txt", flags: Self.renamed, fileID: 7),
        ]) == ["2 /Users/me/app/a.txt"])
    }

    @Test func `renames of different files are not paired`() throws {
        #expect(try entries([
            MacChange(path: "/Users/me/app/a.txt", flags: Self.renamed, fileID: 7),
            MacChange(path: "/Users/me/app/b.txt", flags: Self.renamed, fileID: 8),
        ]) == ["0 /Users/me/app/a.txt", "0 /Users/me/app/b.txt"])
    }

    @Test func `a path keeps its first place so a new folder comes before what is inside it`() throws {
        #expect(try entries([
            MacChange(path: "/Users/me/app/d/", flags: Self.newFolder, fileID: 1),
            MacChange(path: "/Users/me/app/d/f.txt", flags: Self.created, fileID: 2),
            MacChange(path: "/Users/me/app/d", flags: Self.newFolder, fileID: 1),
            MacChange(path: "/Users/me/app/d/f.txt", flags: Self.created, fileID: 2),
        ]) == ["24 /Users/me/app/d", "0 /Users/me/app/d/f.txt"])
    }

    // The guest reported an append to a file it had never looked up as IN_CREATE.
    @Test func `only an edit of a file that was there before is flagged as existing`() throws {
        let modified = UInt32(kFSEventStreamEventFlagItemModified | kFSEventStreamEventFlagItemIsFile)
        #expect(try entries([
            MacChange(path: "/Users/me/app/old.txt", flags: modified, fileID: 3),
            MacChange(path: "/Users/me/app/new.txt", flags: Self.created, fileID: 4),
            MacChange(path: "/Users/me/app/moved-in.txt", flags: Self.renamed, fileID: 5),
        ]) == ["32 /Users/me/app/old.txt", "0 /Users/me/app/new.txt", "0 /Users/me/app/moved-in.txt"])
    }

    @Test func `changes outside the mounted folders send nothing`() {
        #expect(MacChanges.batch([MacChange(path: "/Users/me/other/x", flags: Self.created, fileID: 1)], within: folders) == nil)
    }

    @Test func `paths with spaces, newlines and non-ASCII names travel byte for byte`() throws {
        let name = "/Users/me/app/my notes\nr\u{e9}sum\u{e9}.txt"
        #expect(try entries([MacChange(path: name, flags: Self.created, fileID: 3)]) == ["0 \(name)"])
    }
}
