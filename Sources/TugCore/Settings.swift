import Foundation

public struct Settings: Codable, Sendable, Equatable {
    public var idleStopSeconds = 60
    public var cpus = 4
    public var memoryMiB = 8192
    public var diskFlush = DiskFlush.fsync
    public var subnet: String?
    public var portsOnAllAddresses = false
    public var x86 = Translator.fex
    public var appKeys = AppKeys.mac
    public var appSound = true

    public enum DiskFlush: String, Codable, Sendable, CaseIterable {
        case none, fsync, barrier, full
    }

    public enum Translator: String, Codable, Sendable, CaseIterable {
        case fex, qemu
    }

    // mac: Command is sent to Linux apps as Control, so Cmd+C copies. linux: Command is Super.
    public enum AppKeys: String, Codable, Sendable, CaseIterable {
        case mac, linux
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
        appKeys = try values.decodeIfPresent(AppKeys.self, forKey: .appKeys) ?? defaults.appKeys
        appSound = try values.decodeIfPresent(Bool.self, forKey: .appSound) ?? defaults.appSound
    }

    public static func load() throws -> Settings {
        guard let data = try? Data(contentsOf: Paths.settings) else { return Settings() }
        return try JSONDecoder().decode(Settings.self, from: data)
    }

    public func save() throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try FileManager.default.createDirectory(at: Paths.home, withIntermediateDirectories: true)
        try encoder.encode(self).write(to: Paths.settings, options: .atomic)
    }
}
