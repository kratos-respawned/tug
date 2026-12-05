import Foundation

// Mount sources are VM paths, which are the Mac's own paths under /Users, the one folder the VM shares.
// Paths compare byte for byte: realpath and FSEvents both give names as they are stored on disk.
struct WatchedFolders: Equatable, Sendable {
    static let share = "/Users"

    let roots: [String]
    private let folders: [[UInt8]]
    private let files: Set<[UInt8]>

    init(mounted sources: [String], resolve: (String) -> (path: String, isFolder: Bool)? = Self.resolve) {
        var folders: [String] = []
        var files: Set<String> = []
        for source in sources {
            guard let resolved = resolve(source), Self.isWithin(resolved.path, Self.share), resolved.path != Self.share else { continue }
            if resolved.isFolder {
                folders.append(resolved.path)
            } else {
                files.insert(resolved.path)
            }
        }
        let fileFolders = files.map { ($0 as NSString).deletingLastPathComponent }
        let byLength = Set(folders + fileFolders).sorted { $0.count < $1.count || ($0.count == $1.count && $0 < $1) }
        var roots: [String] = []
        for folder in byLength where !roots.contains(where: { Self.isWithin(folder, $0) }) {
            roots.append(folder)
        }
        self.roots = roots
        self.folders = folders.map { Array($0.utf8) + [UInt8(ascii: "/")] }
        self.files = Set(files.filter { file in !folders.contains { Self.isWithin(file, $0) } }.map { Array($0.utf8) })
    }

    var isEmpty: Bool { roots.isEmpty }

    func contains(_ path: String) -> Bool {
        let bytes = Array(path.utf8)
        return files.contains(bytes) || folders.contains { bytes.starts(with: $0) || bytes == $0.dropLast() }
    }

    private static func isWithin(_ path: String, _ folder: String) -> Bool {
        path.utf8.elementsEqual(folder.utf8) || path.utf8.starts(with: (folder + "/").utf8)
    }

    private static func resolve(_ path: String) -> (path: String, isFolder: Bool)? {
        guard let real = realpath(path, nil) else { return nil }
        defer { free(real) }
        var info = stat()
        guard stat(real, &info) == 0 else { return nil }
        return (String(cString: real), info.st_mode & S_IFMT == S_IFDIR)
    }
}
