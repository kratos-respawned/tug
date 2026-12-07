import Foundation

enum SharedFolders {
    static let users = "/Users"

    // Folders Docker tools mount from the VM itself, even where the Mac has a file of the same name.
    private static let guestPaths = ["/dev", "/proc", "/sys", "/run", "/var/run", "/var/lib/docker", "/etc/localtime", "/etc/timezone"]

    // A bind source the Mac has outside /Users would show up in the container as an empty folder the VM made.
    static func unsharedSource(inCreate body: Data) -> String? {
        guard let host = (try? JSONDecoder().decode(CreateRequest.self, from: body))?.hostConfig else { return nil }
        let binds = (host.binds ?? []).compactMap { $0.split(separator: ":", maxSplits: 1).first.map(String.init) }
        let mounts = (host.mounts ?? []).filter { $0.type == "bind" }.compactMap(\.source)
        return (binds + mounts).first(where: isOnMacOnly)
    }

    static func refusal(for source: String) -> String {
        "bind source path \(source) is on the Mac outside \(users), the only folder Tug shares with its VM, "
            + "so the container would see an empty folder; move it under \(users) or use a volume"
    }

    private static func isOnMacOnly(_ source: String) -> Bool {
        guard source.hasPrefix("/"), !guestPaths.contains(where: { source == $0 || source.hasPrefix($0 + "/") }),
              let real = realpath(source, nil)
        else { return false }
        defer { free(real) }
        let resolved = String(cString: real)
        return resolved != users && !resolved.hasPrefix(users + "/")
    }

    private struct CreateRequest: Decodable {
        let hostConfig: HostConfig?
        enum CodingKeys: String, CodingKey { case hostConfig = "HostConfig" }
    }

    private struct HostConfig: Decodable {
        let binds: [String]?
        let mounts: [Mount]?
        enum CodingKeys: String, CodingKey { case binds = "Binds", mounts = "Mounts" }
    }

    private struct Mount: Decodable {
        let type: String?
        let source: String?
        enum CodingKeys: String, CodingKey { case type = "Type", source = "Source" }
    }
}
