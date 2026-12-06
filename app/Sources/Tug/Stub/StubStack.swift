import Foundation

enum StubStack {
    static let containers: [Container] = [
        .stub("core_pg_db", image: "postgres:16-alpine", project: "core_dev_setup", service: "postgres",
              ports: [.init(host: 5432, container: 5432)], command: "docker-entrypoint.sh postgres",
              mounts: [.init(kind: .volume, source: "core_dev_setup_pg_data", target: "/var/lib/postgresql/data"),
                       .init(kind: .bind, source: "~/work/core_dev_setup/init.sql", target: "/docker-entrypoint-initdb.d/init.sql", readOnly: true)],
              environment: ["POSTGRES_USER=core_dev", "POSTGRES_DB=core_dev", "POSTGRES_PASSWORD=postgres", "PGDATA=/var/lib/postgresql/data"],
              age: 9 * 86_400),
        .stub("core_dev_setup-redis-1", image: "redis:7-alpine", project: "core_dev_setup", service: "redis",
              ports: [.init(host: 6379, container: 6379)], command: "docker-entrypoint.sh redis-server --appendonly yes",
              mounts: [.init(kind: .volume, source: "core_dev_setup_redis_data", target: "/data")], age: 9 * 86_400),
        .stub("core_dev_setup-rabbitmq-1", image: "rabbitmq:3.13-management", project: "core_dev_setup", service: "rabbitmq",
              ports: [.init(host: 5672, container: 5672), .init(host: 15672, container: 15672, isWeb: true)],
              command: "docker-entrypoint.sh rabbitmq-server",
              mounts: [.init(kind: .volume, source: "core_dev_setup_rabbitmq_data", target: "/var/lib/rabbitmq")],
              environment: ["RABBITMQ_DEFAULT_USER=guest", "RABBITMQ_DEFAULT_PASS=guest"], age: 9 * 86_400),
        .stub("kafka", image: "apache/kafka:3.8.0", project: "core_dev_setup", service: "kafka",
              ports: [.init(host: 9092, container: 9092)], command: "/__cacert_entrypoint.sh /etc/kafka/docker/run",
              mounts: [.init(kind: .volume, source: "core_dev_setup_kafka_data", target: "/var/lib/kafka/data")],
              environment: ["KAFKA_NODE_ID=1", "KAFKA_PROCESS_ROLES=broker,controller", "KAFKA_LISTENERS=PLAINTEXT://:9092,CONTROLLER://:9093",
                            "KAFKA_ADVERTISED_LISTENERS=PLAINTEXT://localhost:9092", "KAFKA_LOG_RETENTION_HOURS=168"],
              memoryLimit: 1 << 30, age: 9 * 86_400),
        .stub("core_dev_setup-pgadmin-1", image: "dpage/pgadmin4:8.12", project: "core_dev_setup", service: "pgadmin",
              ports: [.init(host: 5050, container: 80, isWeb: true)], command: "/entrypoint.sh",
              mounts: [.init(kind: .volume, source: "core_dev_setup_pgadmin_data", target: "/var/lib/pgadmin")],
              environment: ["PGADMIN_DEFAULT_EMAIL=admin@core.local", "PGADMIN_DEFAULT_PASSWORD=admin"], age: 9 * 86_400),
        .stub("core_dev_setup-redis-commander-1", image: "rediscommander/redis-commander:latest", project: "core_dev_setup",
              service: "redis-commander", ports: [.init(host: 8081, container: 8081, isWeb: true)],
              command: "/usr/bin/dumb-init -- /redis-commander/docker/entrypoint.sh", environment: ["REDIS_HOSTS=local:redis:6379"],
              age: 9 * 86_400),

        .stub("month_end-api-1", image: "node:22-alpine", project: "month_end", service: "api",
              ports: [.init(host: 3000, container: 3000, isWeb: true)], clock: .shifted(by: -30 * 86_400),
              command: "npm run start:dev", mounts: [.init(kind: .bind, source: "~/work/month-end", target: "/app")],
              environment: ["NODE_ENV=development", "DATABASE_URL=postgres://app:app@db:5432/month_end"],
              age: 2 * 86_400),
        .stub("month_end-db-1", image: "postgres:16-alpine", project: "month_end", service: "db",
              ports: [.init(host: 5433, container: 5432)], clock: .shifted(by: -30 * 86_400),
              command: "docker-entrypoint.sh postgres",
              mounts: [.init(kind: .volume, source: "month_end_db_data", target: "/var/lib/postgresql/data")],
              environment: ["POSTGRES_USER=app", "POSTGRES_PASSWORD=app", "POSTGRES_DB=month_end"],
              age: 2 * 86_400),
        .stub("month_end-cron-1", image: "node:22-alpine", project: "month_end", service: "cron",
              clock: .shifted(by: -30 * 86_400), command: "node jobs/run.js",
              mounts: [.init(kind: .bind, source: "~/work/month-end", target: "/app")],
              age: 2 * 86_400),

        .stub("sqlserver", image: "mcr.microsoft.com/mssql/server:2022-latest",
              ports: [.init(host: 1433, container: 1433)], platform: .x86(running: .fex, nextStart: .fex),
              command: "/opt/mssql/bin/permissions_check.sh /opt/mssql/bin/sqlservr",
              mounts: [.init(kind: .volume, source: "mssql_data", target: "/var/opt/mssql")],
              environment: ["ACCEPT_EULA=Y", "MSSQL_SA_PASSWORD=Passw0rd!", "MSSQL_PID=Developer"],
              memoryLimit: 2 << 30, age: 5 * 86_400),
        .stub("mailpit", image: "axllent/mailpit:v1.20",
              ports: [.init(host: 8025, container: 8025, isWeb: true), .init(host: 1025, container: 1025)],
              clock: .cannotShift, command: "/mailpit", labels: ["tug.clock": "none"], age: 12 * 86_400),
        .stub("worker-smoke", image: "node:20-alpine", state: .restarting, command: "node worker.js",
              mounts: [.init(kind: .bind, source: "~/work/worker-smoke", target: "/app")],
              environment: ["AMQP_URL=amqp://guest:guest@host.docker.internal:5673"], age: 3_600),
        .stub("nginx-scratch", image: "nginx:1.27-alpine", state: .exited(code: 0),
              ports: [.init(host: 8080, container: 80, isWeb: true)], command: "/docker-entrypoint.sh nginx -g 'daemon off;'",
              age: 4 * 86_400),
    ]

    static let images: [ContainerImage] = [
        .stub("postgres", "16-alpine", mb: 276, days: 21, usedBy: ["core_pg_db", "month_end-db-1"]),
        .stub("redis", "7-alpine", mb: 41, days: 30, usedBy: ["core_dev_setup-redis-1"]),
        .stub("rabbitmq", "3.13-management", mb: 268, days: 44, usedBy: ["core_dev_setup-rabbitmq-1"]),
        .stub("apache/kafka", "3.8.0", mb: 384, days: 90, usedBy: ["kafka"]),
        .stub("dpage/pgadmin4", "8.12", mb: 512, days: 60, usedBy: ["core_dev_setup-pgadmin-1"]),
        .stub("rediscommander/redis-commander", "latest", mb: 92, days: 400, usedBy: ["core_dev_setup-redis-commander-1"]),
        .stub("mcr.microsoft.com/mssql/server", "2022-latest", mb: 1_610, days: 33, arch: "amd64", usedBy: ["sqlserver"]),
        .stub("axllent/mailpit", "v1.20", mb: 33, days: 70, usedBy: ["mailpit"]),
        .stub("node", "22-alpine", mb: 157, days: 12, usedBy: ["month_end-api-1", "month_end-cron-1"]),
        .stub("node", "20-alpine", mb: 135, days: 40, usedBy: ["worker-smoke"]),
        .stub("nginx", "1.27-alpine", mb: 48, days: 50, usedBy: ["nginx-scratch"]),
        .stub("python", "3.12-slim", mb: 155, days: 18),
        .stub("golang", "1.23", mb: 862, days: 65),
        .stub("alpine", "3.20", mb: 8, days: 100),
        .stub("<none>", nil, mb: 412, days: 6),
    ]

    static let volumes: [Volume] = [
        .stub("core_dev_setup_pg_data", mb: 1_843, days: 9, usedBy: ["core_pg_db"]),
        .stub("core_dev_setup_redis_data", mb: 3, days: 9, usedBy: ["core_dev_setup-redis-1"]),
        .stub("core_dev_setup_rabbitmq_data", mb: 21, days: 9, usedBy: ["core_dev_setup-rabbitmq-1"]),
        .stub("core_dev_setup_kafka_data", mb: 640, days: 9, usedBy: ["kafka"]),
        .stub("core_dev_setup_pgadmin_data", mb: 2, days: 9, usedBy: ["core_dev_setup-pgadmin-1"]),
        .stub("month_end_db_data", mb: 96, days: 2, usedBy: ["month_end-db-1"]),
        .stub("mssql_data", mb: 304, days: 5, usedBy: ["sqlserver"]),
        .stub("buildx_buildkit_tug0_state", mb: 2_210, days: 30),
        .stub(Noise.hex("anonymous-1"), mb: 128, days: 22),
        .stub(Noise.hex("anonymous-2"), mb: 0, days: 40),
    ]

    static let networks: [Network] = [
        .init(name: "bridge", driver: "bridge", subnet: "172.17.0.0/16", gateway: "172.17.0.1",
              usedBy: ["sqlserver", "mailpit", "worker-smoke"], isBuiltIn: true),
        .init(name: "host", driver: "host", usedBy: [], isBuiltIn: true),
        .init(name: "none", driver: "null", usedBy: [], isBuiltIn: true),
        .init(name: "core_dev_setup_default", driver: "bridge", subnet: "172.18.0.0/16", gateway: "172.18.0.1",
              usedBy: ["core_pg_db", "core_dev_setup-redis-1", "core_dev_setup-rabbitmq-1", "kafka",
                       "core_dev_setup-pgadmin-1", "core_dev_setup-redis-commander-1"]),
        .init(name: "month_end_default", driver: "bridge", subnet: "172.19.0.0/16", gateway: "172.19.0.1",
              usedBy: ["month_end-api-1", "month_end-db-1", "month_end-cron-1"]),
        .init(name: "scratch_default", driver: "bridge", subnet: "172.20.0.0/16", gateway: "172.20.0.1", usedBy: []),
    ]
}

extension Container {
    static func stub(_ name: String, image: String, project: String? = nil, service: String? = nil,
                     state: ContainerState = .running, ports: [PublishedPort] = [], clock: ContainerClock = .followsMac,
                     platform: Platform = .arm64, command: String, mounts: [Mount] = [], environment: [String] = [],
                     labels: [String: String] = [:], memoryLimit: Int64 = 0, age: TimeInterval) -> Container {
        var allLabels = labels
        if let project, let service {
            allLabels["com.docker.compose.project"] = project
            allLabels["com.docker.compose.service"] = service
            allLabels["com.docker.compose.config-files"] = "~/work/\(project)/docker-compose.yml"
            allLabels["com.docker.compose.version"] = "2.30.3"
        }
        let path = "PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin"
        return Container(id: Noise.hex(name), name: name, image: image, project: project, state: state, ports: ports,
                         clock: clock, platform: platform, command: command, mounts: mounts,
                         environment: [path] + environment, labels: allLabels, memoryLimit: memoryLimit,
                         created: Date(timeIntervalSinceNow: -age))
    }
}

extension ContainerImage {
    static func stub(_ repository: String, _ tag: String?, mb: Int64, days: Double, arch: String = "arm64",
                     usedBy: [String] = []) -> ContainerImage {
        ContainerImage(id: "sha256:" + Noise.hex(repository + (tag ?? "")), repository: repository, tags: tag.map { [$0] } ?? [],
                       size: mb << 20, created: Date(timeIntervalSinceNow: -days * 86_400), architecture: arch, usedBy: usedBy)
    }
}

extension Volume {
    static func stub(_ name: String, mb: Int64, days: Double, usedBy: [String] = []) -> Volume {
        Volume(name: name, size: mb << 20, created: Date(timeIntervalSinceNow: -days * 86_400), usedBy: usedBy)
    }
}
