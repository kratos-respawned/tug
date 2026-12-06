import Foundation

// Docker's records as the app's models. Clock and translator come later, from tugd (see LiveEngine.dressed).
nonisolated enum DockerReading {
    static let projectLabel = "com.docker.compose.project"
    private static let webPorts: Set<Int> = [80, 443, 3000, 3001, 4000, 4200, 5000, 5050, 5173, 5601, 8000, 8008, 8025, 8080, 8081,
                                             8088, 8443, 8888, 9000, 9001, 9090, 15672, 16686]

    static func container(_ summary: DockerRecords.ContainerSummary) -> Container {
        let labels = summary.Labels ?? [:]
        var ports: [PublishedPort] = []
        for port in summary.Ports ?? [] {
            guard let host = port.PublicPort else { continue }
            ports.append(published(host: host, container: port.PrivatePort, address: port.IP, transport: port.Type))
        }
        return Container(id: summary.Id, name: name(summary.Names?.first), image: summary.Image ?? "",
                         project: labels[projectLabel], state: state(summary.State, exitCode: exitCode(in: summary.Status)),
                         ports: unique(ports), clock: .followsMac, platform: .arm64, command: summary.Command ?? "",
                         mounts: (summary.Mounts ?? []).compactMap(mount), environment: [], labels: labels, memoryLimit: 0,
                         created: Date(timeIntervalSince1970: TimeInterval(summary.Created ?? 0)),
                         networks: summary.NetworkSettings?.Networks.map { $0.keys.sorted() } ?? [], imageID: summary.ImageID ?? "")
    }

    static func container(_ details: DockerRecords.ContainerDetails) -> Container {
        let labels = details.Config?.Labels ?? [:]
        var ports: [PublishedPort] = []
        for (key, bindings) in details.NetworkSettings?.Ports ?? [:] {
            let parts = key.split(separator: "/")
            guard let inside = parts.first.flatMap({ Int($0) }) else { continue }
            for binding in bindings ?? [] {
                guard let host = binding.HostPort.flatMap(Int.init) else { continue }
                ports.append(published(host: host, container: inside, address: binding.HostIp, transport: parts.dropFirst().first.map(String.init)))
            }
        }
        let command = ([details.Path ?? ""] + (details.Args ?? [])).filter { !$0.isEmpty }.joined(separator: " ")
        return Container(id: details.Id, name: name(details.Name), image: details.Config?.Image ?? details.Image ?? "",
                         project: labels[projectLabel], state: state(details.State?.Status, exitCode: details.State?.ExitCode ?? 0),
                         ports: unique(ports).sorted { $0.host < $1.host }, clock: .followsMac, platform: .arm64, command: command,
                         mounts: (details.Mounts ?? []).compactMap(mount), environment: details.Config?.Env ?? [], labels: labels,
                         memoryLimit: details.HostConfig?.Memory ?? 0, created: date(details.Created) ?? .distantPast,
                         networks: details.NetworkSettings?.Networks.map { $0.keys.sorted() } ?? [], imageID: details.Image ?? "")
    }

    static func image(_ summary: DockerRecords.ImageSummary, architecture: String?, usedBy: [String]) -> ContainerImage {
        let references = (summary.RepoTags ?? []).filter { $0 != "<none>:<none>" }
        let repository = references.first.map { Self.repository(of: $0) } ?? summary.RepoDigests?.first.map { String($0.prefix { $0 != "@" }) } ?? "<none>"
        let tags = references.filter { Self.repository(of: $0) == repository }.map { Self.tag(of: $0) }
        return ContainerImage(id: summary.Id, repository: repository, tags: tags, size: summary.Size ?? 0,
                              created: Date(timeIntervalSince1970: TimeInterval(summary.Created ?? 0)),
                              architecture: architecture ?? "", usedBy: usedBy)
    }

    static func network(_ summary: DockerRecords.NetworkSummary, usedBy: [String]) -> Network {
        let config = summary.IPAM?.Config?.first
        return Network(name: summary.Name, driver: summary.Driver ?? "", subnet: config?.Subnet, gateway: config?.Gateway,
                       usedBy: usedBy, isBuiltIn: ["bridge", "host", "none"].contains(summary.Name))
    }

    static func volume(_ record: DockerRecords.VolumeList.Volume, size: Int64?, usedBy: [String]) -> Volume {
        Volume(name: record.Name, driver: record.Driver ?? "local", size: size, created: date(record.CreatedAt) ?? .distantPast, usedBy: usedBy)
    }

    static func state(_ text: String?, exitCode: Int) -> ContainerState {
        switch text {
        case "running": .running
        case "restarting": .restarting
        case "paused": .paused
        case "removing": .stopping
        default: .exited(code: exitCode)
        }
    }

    // "Exited (137) 2 hours ago"
    static func exitCode(in status: String?) -> Int {
        guard let status, let open = status.firstIndex(of: "("), let close = status.firstIndex(of: ")"), open < close else { return 0 }
        return Int(status[status.index(after: open)..<close]) ?? 0
    }

    static func repository(of reference: String) -> String {
        guard let colon = reference.lastIndex(of: ":"), !reference[colon...].contains("/") else { return reference }
        return String(reference[..<colon])
    }

    private static func tag(of reference: String) -> String {
        guard let colon = reference.lastIndex(of: ":"), !reference[colon...].contains("/") else { return "latest" }
        return String(reference[reference.index(after: colon)...])
    }

    private static func name(_ raw: String?) -> String {
        String((raw ?? "").trimmingPrefix("/"))
    }

    private static func published(host: Int, container: Int, address: String?, transport: String?) -> PublishedPort {
        let transport = transport ?? "tcp"
        return PublishedPort(host: host, container: container, isWeb: transport == "tcp" && webPorts.contains(container),
                             onAllAddresses: [nil, "", "0.0.0.0", "::"].contains(address), transport: transport)
    }

    // Docker lists a port once for IPv4 and once for IPv6.
    private static func unique(_ ports: [PublishedPort]) -> [PublishedPort] {
        var seen: Set<PublishedPort> = []
        return ports.filter { seen.insert($0).inserted }
    }

    private static func mount(_ record: DockerRecords.ContainerSummary.Mount) -> Mount? {
        switch record.Type {
        case "volume": Mount(kind: .volume, source: record.Name ?? record.Source ?? "", target: record.Destination ?? "", readOnly: record.RW == false)
        case "bind": Mount(kind: .bind, source: record.Source ?? "", target: record.Destination ?? "", readOnly: record.RW == false)
        default: nil
        }
    }

    private static func date(_ text: String?) -> Date? {
        guard let text else { return nil }
        return LogLineReader.timestamp(Array(text.utf8)[...]) ?? (try? Date(text, strategy: .iso8601))
    }
}
