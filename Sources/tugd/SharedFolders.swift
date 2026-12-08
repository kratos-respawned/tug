import Foundation

enum SharedFolders {
    static let users = "/Users"

    // Places only a Mac has, so a source there means the Mac; every other path outside /Users means the VM's own.
    private static let macOnly = ["/tmp", "/private", "/var/folders", "/Volumes", "/Applications", "/Library", "/System", "/cores",
                                  "/opt/homebrew", "/usr/local"]

    // The VM's folder of Tug's own sockets and app sessions; tug-runc refuses it in the VM too, whoever asks.
    private static let tugRun = ["/run/tug", "/var/run/tug"]

    static func refusal(inCreate body: Data) -> String? {
        guard let host = (try? JSONDecoder().decode(CreateRequest.self, from: body))?.hostConfig else { return nil }
        let binds = (host.binds ?? []).compactMap { $0.split(separator: ":", maxSplits: 1).first.map(String.init) }
        let sources = binds + (host.mounts ?? []).filter { $0.type == "bind" }.compactMap(\.source)
        if let source = sources.first(where: isOnMacOnly) {
            return "bind source path \(source) is on the Mac outside \(users), the only folder Tug shares with its VM, "
                + "so the container would see an empty folder; move it under \(users) or use a volume"
        }
        if let source = sources.first(where: { source in tugRun.contains { source == $0 || source.hasPrefix($0 + "/") } }) {
            return "bind source path \(source) is in the VM's /run/tug, which holds Tug's own sockets; a container cannot mount it"
        }
        return nil
    }

    private static func isOnMacOnly(_ source: String) -> Bool {
        macOnly.contains { source == $0 || source.hasPrefix($0 + "/") } && FileManager.default.fileExists(atPath: source)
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
