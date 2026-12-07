import CoreServices
import Foundation

// IgnoreSelf drops every change libkrun makes for the guest, since it runs in this process, so a
// container's own writes never come back as events and nothing the guest does in reply can loop.
final class MacFolderWatcher: @unchecked Sendable {
    // Everything below is touched only on `queue`, which is also where FSEvents calls back.
    private let queue = DispatchQueue(label: "mac folder watcher")
    private let agent: GuestAgent
    private var folders = WatchedFolders(mounted: [])
    private var stream: FSEventStreamRef?
    private var lastEvent = FSEventStreamEventId(kFSEventStreamEventIdSinceNow)
    private var guest: Int32 = -1

    private static let latency: CFTimeInterval = 0.03
    private static let rescanLimit = 20000
    private static let newFileAge: Double = 5
    private static let flags = FSEventStreamCreateFlags(kFSEventStreamCreateFlagFileEvents | kFSEventStreamCreateFlagUseCFTypes
        | kFSEventStreamCreateFlagUseExtendedData | kFSEventStreamCreateFlagNoDefer | kFSEventStreamCreateFlagIgnoreSelf)

    init(agent: GuestAgent) {
        self.agent = agent
    }

    func watch(_ mounted: [String]) {
        queue.async { [self] in
            let wanted = WatchedFolders(mounted: mounted)
            guard wanted != folders else { return }
            folders = wanted
            restart()
            log(folders.isEmpty ? "watching no Mac folders" : "watching \(folders.roots.joined(separator: ", "))")
        }
    }

    // A new stream resumes from the last event the old one delivered, so nothing is missed in between.
    private func restart() {
        if let stream {
            FSEventStreamFlushSync(stream)
            FSEventStreamStop(stream)
            FSEventStreamInvalidate(stream)
            FSEventStreamRelease(stream)
            self.stream = nil
        }
        guard !folders.isEmpty else {
            lastEvent = FSEventStreamEventId(kFSEventStreamEventIdSinceNow)
            return
        }
        var context = FSEventStreamContext(version: 0, info: Unmanaged.passUnretained(self).toOpaque(), retain: nil, release: nil, copyDescription: nil)
        let callback: FSEventStreamCallback = { _, info, count, paths, flags, ids in
            let watcher = Unmanaged<MacFolderWatcher>.fromOpaque(info!).takeUnretainedValue()
            let details = Unmanaged<CFArray>.fromOpaque(paths).takeUnretainedValue() as? [[String: Any]] ?? []
            watcher.received(zip(details, UnsafeBufferPointer(start: flags, count: count)).map { detail, flags in
                MacChange(path: detail[kFSEventStreamEventExtendedDataPathKey] as? String ?? "", flags: flags,
                          fileID: (detail[kFSEventStreamEventExtendedFileIDKey] as? NSNumber)?.uint64Value ?? 0)
            }, last: count > 0 ? ids[count - 1] : nil)
        }
        stream = FSEventStreamCreate(nil, callback, &context, folders.roots as CFArray, lastEvent, Self.latency, Self.flags)
        guard let stream else { return }
        FSEventStreamSetDispatchQueue(stream, queue)
        FSEventStreamStart(stream)
    }

    private func received(_ changes: [MacChange], last: FSEventStreamEventId?) {
        if let last { lastEvent = last }
        var rescanBudget = Self.rescanLimit
        let expanded = changes.flatMap { change in
            change.flags & UInt32(kFSEventStreamEventFlagMustScanSubDirs) != 0
                ? Self.everything(in: change.path, budget: &rescanBudget) : [Self.withoutOldCreation(change)]
        }
        guard let batch = MacChanges.batch(expanded, within: folders) else { return }
        send(batch)
    }

    // FSEvents keeps flagging a file as created in later events for it; one born seconds ago is not new now.
    private static func withoutOldCreation(_ change: MacChange) -> MacChange {
        let created = UInt32(kFSEventStreamEventFlagItemCreated)
        var info = stat()
        guard change.flags & created != 0, !change.isFolder, lstat(change.path, &info) == 0,
              Double(info.st_birthtimespec.tv_sec) < Date().timeIntervalSince1970 - Self.newFileAge else { return change }
        return MacChange(path: change.path, flags: change.flags & ~created, fileID: change.fileID)
    }

    // FSEvents dropped the details under this folder, so every path in it is offered to the guest. Files the
    // guest has already read again look unchanged to it, so every file gets an event, changed or not.
    private static func everything(in folder: String, budget: inout Int) -> [MacChange] {
        let root = MacChange(path: folder, flags: UInt32(kFSEventStreamEventFlagItemIsDir), fileID: 0)
        // A home folder is too big to offer again in full; a machine still reads the new contents, without their events.
        guard folder != NSHomeDirectory() else { return [root] }
        log("rescanning \(root.path)")
        var found = [root]
        root.path.withCString { start in
            var roots: [UnsafeMutablePointer<CChar>?] = [UnsafeMutablePointer(mutating: start), nil]
            guard let walk = fts_open(&roots, FTS_PHYSICAL | FTS_NOCHDIR | FTS_NOSTAT, nil) else { return }
            defer { fts_close(walk) }
            while budget > 0, let entry = fts_read(walk) {
                guard entry.pointee.fts_level > 0, Int32(entry.pointee.fts_info) != FTS_DP else { continue }
                found.append(MacChange(path: String(cString: entry.pointee.fts_path), flags: 0, fileID: 0))
                budget -= 1
            }
        }
        return found
    }

    private func send(_ batch: Data) {
        for _ in 0..<2 {
            if guest < 0 { guest = (try? agent.macChanges()) ?? -1 }
            guard guest >= 0 else { return }
            if batch.withUnsafeBytes({ Relay.writeAll(guest, $0) }) { return }
            close(guest)
            guest = -1
        }
        log("lost a batch of Mac file changes")
    }
}
