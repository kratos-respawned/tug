import Foundation

enum StubFiles {
    static func tree(for container: Container) -> [FileNode] {
        let workload = Workload(image: container.image)
        var root: [FileNode] = [
            folder("/bin", files: [("busybox", 919_304, "-rwxr-xr-x"), ("sh", 919_304, "lrwxrwxrwx")]),
            folder("/etc", files: [("hostname", 13, "-rw-r--r--"), ("hosts", 174, "-rw-r--r--"),
                                   ("os-release", 164, "-rw-r--r--"), ("resolv.conf", 58, "-rw-r--r--")]),
            folder("/tmp", files: []),
            folder("/usr", children: [folder("/usr/local", children: [folder("/usr/local/bin", files: [("docker-entrypoint.sh", 12_438, "-rwxr-xr-x")])])]),
        ]
        root.append(contentsOf: workloadFolders(workload))
        for mount in container.mounts where mount.kind == .bind {
            let target = mount.target as NSString
            if target.pathExtension.isEmpty {
                root.append(folder(mount.target, files: [("package.json", 1_884, "-rw-r--r--"), ("tsconfig.json", 612, "-rw-r--r--"),
                                                         ("README.md", 2_140, "-rw-r--r--")]))
            } else {
                root.append(folder(target.deletingLastPathComponent, files: [(target.lastPathComponent, 4_210, "-rw-r--r--")]))
            }
        }
        return root.sorted { $0.path < $1.path }
    }

    private static func workloadFolders(_ workload: Workload) -> [FileNode] {
        switch workload {
        case .postgres:
            [folder("/var", children: [folder("/var/lib", children: [folder("/var/lib/postgresql", children: [
                folder("/var/lib/postgresql/data", children: [
                    folder("/var/lib/postgresql/data/base", files: [("1", nil, "drwx------"), ("4", nil, "drwx------"), ("16384", nil, "drwx------")]),
                    folder("/var/lib/postgresql/data/pg_wal", files: [("000000010000000000000003", 16 << 20, "-rw-------")]),
                ], files: [("PG_VERSION", 3, "-rw-------"), ("pg_hba.conf", 5_743, "-rw-------"), ("postgresql.conf", 29_525, "-rw-------")]),
            ])])])]
        case .kafka:
            [folder("/var", children: [folder("/var/lib", children: [folder("/var/lib/kafka", children: [
                folder("/var/lib/kafka/data", files: [("meta.properties", 94, "-rw-r--r--"), ("orders.created-0", nil, "drwxr-xr-x"),
                                                      ("__consumer_offsets-12", nil, "drwxr-xr-x")]),
            ])])])]
        case .redis:
            [folder("/data", files: [("dump.rdb", 88_214, "-rw-r--r--"), ("appendonlydir", nil, "drwxr-xr-x")])]
        default:
            [folder("/var", children: [folder("/var/log", files: [])])]
        }
    }

    private static func folder(_ path: String, children: [FileNode] = [], files: [(String, Int64?, String)] = []) -> FileNode {
        let fileNodes = files.map { FileNode(path: path + "/" + $0.0, size: $0.1, mode: $0.2, children: $0.2.hasPrefix("d") ? [] : nil) }
        return FileNode(path: path, size: nil, mode: "drwxr-xr-x", children: children + fileNodes)
    }
}
