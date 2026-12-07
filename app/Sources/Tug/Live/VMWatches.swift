import Foundation

// One source per folder and per process, kept from one reload to the next, so a burst of changes never stacks
// sources up or leaves a moment in which a change goes unseen.
final class VMWatches {
    private var folders: [Folder: any DispatchSourceFileSystemObject] = [:]
    private var processes: [pid_t: any DispatchSourceProcess] = [:]
    private let changed: () -> Void

    // A folder deleted and made again under the same name is a new folder, which the old descriptor does not see.
    private struct Folder: Hashable {
        let path: String
        let inode: ino_t
    }

    init(changed: @escaping () -> Void) {
        self.changed = changed
    }

    isolated deinit {
        folders.values.forEach { $0.cancel() }
        processes.values.forEach { $0.cancel() }
    }

    func watch(folders wanted: [URL], processes running: [pid_t]) {
        let wanted = Set(wanted.compactMap(Self.folder))
        let running = Set(running)
        for folder in Set(folders.keys).subtracting(wanted) { folders.removeValue(forKey: folder)?.cancel() }
        for pid in Set(processes.keys).subtracting(running) { processes.removeValue(forKey: pid)?.cancel() }
        for folder in wanted where folders[folder] == nil { folders[folder] = watch(folder) }
        for pid in running where processes[pid] == nil { processes[pid] = watch(pid) }
    }

    private static func folder(_ url: URL) -> Folder? {
        var info = stat()
        guard stat(url.path, &info) == 0 else { return nil }
        return Folder(path: url.path, inode: info.st_ino)
    }

    private func watch(_ folder: Folder) -> (any DispatchSourceFileSystemObject)? {
        let descriptor = open(folder.path, O_EVTONLY)
        guard descriptor >= 0 else { return nil }
        let source = DispatchSource.makeFileSystemObjectSource(fileDescriptor: descriptor, eventMask: [.write, .delete, .rename], queue: .main)
        source.setEventHandler { [weak self] in MainActor.assumeIsolated { self?.changed() } }
        source.setCancelHandler { close(descriptor) }
        source.resume()
        return source
    }

    private func watch(_ pid: pid_t) -> any DispatchSourceProcess {
        let source = DispatchSource.makeProcessSource(identifier: pid, eventMask: .exit, queue: .main)
        source.setEventHandler { [weak self] in
            MainActor.assumeIsolated {
                self?.processes.removeValue(forKey: pid)?.cancel()
                self?.changed()
            }
        }
        source.resume()
        return source
    }
}
