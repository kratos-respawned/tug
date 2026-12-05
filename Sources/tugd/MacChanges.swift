import CoreServices
import Foundation

struct MacChange: Equatable, Sendable {
    let path: String
    let flags: UInt32
    let fileID: UInt64

    // FSEvents and URL end a folder's path with a slash.
    init(path: String, flags: UInt32, fileID: UInt64) {
        self.path = path.utf8.count > 1 && path.utf8.last == UInt8(ascii: "/") ? String(path.dropLast()) : path
        self.flags = flags
        self.fileID = fileID
    }

    var isRename: Bool { flags & UInt32(kFSEventStreamEventFlagItemRenamed) != 0 }
    var isFolder: Bool { flags & UInt32(kFSEventStreamEventFlagItemIsDir) != 0 }
    var isNewFolder: Bool { isFolder && flags & UInt32(kFSEventStreamEventFlagItemCreated) != 0 }
    var isEditedFile: Bool {
        flags & UInt32(kFSEventStreamEventFlagItemIsFile) != 0
            && flags & UInt32(kFSEventStreamEventFlagItemCreated | kFSEventStreamEventFlagItemRenamed) == 0
    }
}

// The guest agent's wire format: a 4 byte length, then per change a flags byte (the guest kernel's
// FUSE_HOST_CHANGE_* flags) and the path ending in NUL.
enum MacChanges {
    static let movedFrom: UInt8 = 1 << 1
    static let movedTo: UInt8 = 1 << 2
    static let folder: UInt8 = 1 << 3
    static let newFolder: UInt8 = 1 << 4
    static let existed: UInt8 = 1 << 5

    // FSEvents flags pile up over a file's life, so they only say which paths to look at; the guest compares
    // what it cached with a fresh lookup to tell create, change and delete apart. A lookup cannot see three
    // things: a rename, which FSEvents reports as two adjacent events for the same file ID, a new folder
    // that a process in the guest found before its event arrived, and an edit of a file the guest never
    // looked up, which it would take for a new one.
    static func batch(_ changes: [MacChange], within folders: WatchedFolders) -> Data? {
        var entries: [(path: String, flags: UInt8)] = []
        var seen: Set<String> = []
        var index = changes.startIndex
        while index < changes.endIndex {
            let change = changes[index]
            let next = changes.index(after: index)
            if change.isRename, next < changes.endIndex, changes[next].isRename, changes[next].fileID == change.fileID {
                for (side, move) in [(change, movedFrom), (changes[next], movedTo)] where folders.contains(side.path) {
                    entries.append((side.path, move | (change.isFolder ? folder : 0)))
                    seen.insert(side.path)
                }
                index = changes.index(after: next)
                continue
            }
            if folders.contains(change.path), seen.insert(change.path).inserted {
                entries.append((change.path, (change.isFolder ? folder : 0) | (change.isNewFolder ? newFolder : 0) | (change.isEditedFile ? existed : 0)))
            }
            index = next
        }
        guard !entries.isEmpty else { return nil }
        var body = Data()
        for entry in entries {
            body.append(entry.flags)
            body.append(contentsOf: entry.path.utf8)
            body.append(0)
        }
        var length = UInt32(body.count).bigEndian
        return Data(bytes: &length, count: 4) + body
    }
}
