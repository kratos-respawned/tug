import Foundation

public struct Status: Codable, Sendable, Equatable {
    public var startedAt: Date
    public var cpus: Int
    public var hostMemoryBytes: UInt64
    public var cpuPercent: Double
    public var guestMemoryTotal: Int64
    public var guestMemoryAvailable: Int64
    public var translator: String
    public var containers: [Container]
    public var subnet: String?
    public var settings: Settings?
    public var machines: [MachineInfo]?
    public var androids: [AndroidInfo]?

    public struct Container: Codable, Sendable, Equatable {
        public var name: String
        public var image: String
        public var label: String?
        public var offsetSeconds: Int64
        public var translator: String?

        public init(name: String, image: String, label: String?, offsetSeconds: Int64, translator: String?) {
            self.name = name
            self.image = image
            self.label = label
            self.offsetSeconds = offsetSeconds
            self.translator = translator
        }
    }

    public init(startedAt: Date, cpus: Int, hostMemoryBytes: UInt64, cpuPercent: Double,
                guestMemoryTotal: Int64, guestMemoryAvailable: Int64, translator: String, containers: [Container],
                subnet: String? = nil, settings: Settings? = nil) {
        self.startedAt = startedAt
        self.cpus = cpus
        self.hostMemoryBytes = hostMemoryBytes
        self.cpuPercent = cpuPercent
        self.guestMemoryTotal = guestMemoryTotal
        self.guestMemoryAvailable = guestMemoryAvailable
        self.translator = translator
        self.containers = containers
        self.subnet = subnet
        self.settings = settings
    }
}
