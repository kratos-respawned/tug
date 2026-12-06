import Foundation

// What the Docker Engine API sends, only the fields Tug reads.
nonisolated enum DockerRecords {
    struct ContainerSummary: Decodable, Sendable {
        let Id: String
        let Names: [String]?
        let Image: String?
        let ImageID: String?
        let Command: String?
        let Created: Int64?
        let Ports: [Port]?
        let Labels: [String: String]?
        let State: String?
        let Status: String?
        let Mounts: [Mount]?
        let NetworkSettings: Networks?

        struct Port: Decodable, Sendable {
            let IP: String?
            let PrivatePort: Int
            let PublicPort: Int?
            let `Type`: String?
        }

        struct Mount: Decodable, Sendable {
            let `Type`: String?
            let Name: String?
            let Source: String?
            let Destination: String?
            let RW: Bool?
        }

        struct Networks: Decodable, Sendable {
            let Networks: [String: Empty]?
        }
    }

    struct Empty: Decodable, Sendable {}

    struct ContainerDetails: Decodable, Sendable {
        let Id: String
        let Name: String?
        let Created: String?
        let Path: String?
        let Args: [String]?
        let Image: String?
        let State: State?
        let Config: Config?
        let HostConfig: HostConfig?
        let Mounts: [ContainerSummary.Mount]?
        let NetworkSettings: NetworkSettings?

        struct State: Decodable, Sendable {
            let Status: String?
            let ExitCode: Int?
        }

        struct Config: Decodable, Sendable {
            let Image: String?
            let Env: [String]?
            let Labels: [String: String]?
            let Tty: Bool?
        }

        struct HostConfig: Decodable, Sendable {
            let Memory: Int64?
        }

        struct NetworkSettings: Decodable, Sendable {
            let Ports: [String: [Binding]?]?
            let Networks: [String: Empty]?
        }

        struct Binding: Decodable, Sendable {
            let HostIp: String?
            let HostPort: String?
        }
    }

    struct ImageSummary: Decodable, Sendable {
        let Id: String
        let RepoTags: [String]?
        let RepoDigests: [String]?
        let Size: Int64?
        let Created: Int64?
    }

    struct ImageDetails: Decodable, Sendable {
        let Architecture: String?
    }

    struct VolumeList: Decodable, Sendable {
        let Volumes: [Volume]?

        struct Volume: Decodable, Sendable {
            let Name: String
            let Driver: String?
            let CreatedAt: String?
        }
    }

    struct DiskUsage: Decodable, Sendable {
        let Volumes: [Volume]?

        struct Volume: Decodable, Sendable {
            let Name: String
            let UsageData: Usage?
        }

        struct Usage: Decodable, Sendable {
            let Size: Int64?
        }
    }

    struct NetworkSummary: Decodable, Sendable {
        let Name: String
        let Id: String?
        let Driver: String?
        let IPAM: IPAM?

        struct IPAM: Decodable, Sendable {
            let Config: [Config]?
        }

        struct Config: Decodable, Sendable {
            let Subnet: String?
            let Gateway: String?
        }
    }

    struct Event: Decodable, Sendable {
        let `Type`: String?
        let Action: String?
        let Actor: Actor?

        struct Actor: Decodable, Sendable {
            let ID: String?
            let Attributes: [String: String]?
        }
    }

    struct Stats: Decodable, Sendable {
        let read: String?
        let cpu_stats: CPU?
        let precpu_stats: CPU?
        let memory_stats: Memory?
        let networks: [String: NetworkIO]?
        let blkio_stats: BlockIO?

        struct CPU: Decodable, Sendable {
            let cpu_usage: Usage?
            let system_cpu_usage: UInt64?
            let online_cpus: Int?

            struct Usage: Decodable, Sendable {
                let total_usage: UInt64?
            }
        }

        struct Memory: Decodable, Sendable {
            let usage: Int64?
            let limit: Int64?
            let stats: [String: Int64]?
        }

        struct NetworkIO: Decodable, Sendable {
            let rx_bytes: UInt64?
            let tx_bytes: UInt64?
        }

        struct BlockIO: Decodable, Sendable {
            let io_service_bytes_recursive: [Entry]?

            struct Entry: Decodable, Sendable {
                let op: String?
                let value: UInt64?
            }
        }
    }

    struct PullMessage: Decodable, Sendable {
        let status: String?
        let id: String?
        let error: String?
        let progressDetail: Progress?

        struct Progress: Decodable, Sendable {
            let current: Int64?
            let total: Int64?
        }
    }
}
