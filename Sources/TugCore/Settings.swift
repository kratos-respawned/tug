import Foundation

public struct Settings: Codable, Sendable {
    public var idleStopSeconds = 60
    public var cpus = 4
    public var memoryMiB = 8192
    public var diskFlush = DiskFlush.fsync
    public var subnet: String?
    public var portsOnAllAddresses = false
    public var x86 = Translator.fex

    public enum DiskFlush: String, Codable, Sendable {
        case fsync, none
    }

    public enum Translator: String, Codable, Sendable {
        case fex, qemu
    }

    public init() {}

    public init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        let defaults = Settings()
        idleStopSeconds = try values.decodeIfPresent(Int.self, forKey: .idleStopSeconds) ?? defaults.idleStopSeconds
        cpus = try values.decodeIfPresent(Int.self, forKey: .cpus) ?? defaults.cpus
        memoryMiB = try values.decodeIfPresent(Int.self, forKey: .memoryMiB) ?? defaults.memoryMiB
        diskFlush = try values.decodeIfPresent(DiskFlush.self, forKey: .diskFlush) ?? defaults.diskFlush
        subnet = try values.decodeIfPresent(String.self, forKey: .subnet)
        portsOnAllAddresses = try values.decodeIfPresent(Bool.self, forKey: .portsOnAllAddresses) ?? defaults.portsOnAllAddresses
        x86 = try values.decodeIfPresent(Translator.self, forKey: .x86) ?? defaults.x86
    }

    public static func load() throws -> Settings {
        guard let data = try? Data(contentsOf: Paths.settings) else { return Settings() }
        return try JSONDecoder().decode(Settings.self, from: data)
    }
}
