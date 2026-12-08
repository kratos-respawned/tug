import Foundation

enum StubWorstCase {
    private static let project = "northwind-industries-holdings-payments-reconciliation"
    private static let registry = "123456789012.dkr.ecr.ap-southeast-2.amazonaws.com/platform/payments"
    private static let token = "eyJhbGciOiJSUzI1NiIsInR5cCI6IkpXVCIsImtpZCI6IjVmM2E5YzEifQ.eyJzdWIiOiJyZWNvbmNpbGlhdGlvbi1zZXJ2aWNlIiwiYXVkIjoibGVkZ2VyIiwiaXNzIjoiaHR0cHM6Ly9hdXRoLm5vcnRod2luZC1pbmR1c3RyaWVzLWhvbGRpbmdzLmV4YW1wbGUuY29tIiwiZXhwIjoxNzk2NTU0NDAwfQ.Q2hhbmdlTWVQbGVhc2VUaGlzSXNOb3RBUmVhbFNpZ25hdHVyZUp1c3RBTG9uZ09uZQ"

    static let containers: [Container] = [
        .stub("\(project)-ledger-snapshot-exporter-1", image: "\(registry)/reconciliation-ledger-snapshot-exporter:2026.12.06-rc.3-7f3a9c1",
              project: project, service: "ledger-snapshot-exporter",
              ports: [3000, 3001, 9229, 5005, 8080, 8443, 50051, 65535].map { PublishedPort(host: $0, container: $0, isWeb: $0 == 8080) },
              clock: .shifted(by: -(400 * 86_400 + 23 * 3_600)), platform: .x86(running: .qemu, nextStart: .fex),
              command: "/usr/local/bin/java -XX:+UseZGC -XX:MaxRAMPercentage=75 -Dspring.profiles.active=reconciliation,ledger,snapshot -jar /opt/app/reconciliation-ledger-snapshot-exporter-2026.12.06-rc.3-all.jar --spring.config.additional-location=/etc/northwind/",
              mounts: [.init(kind: .bind, source: "~/work/northwind-industries-holdings/payments/reconciliation/ledger-snapshot-exporter/config/environments/development", target: "/etc/northwind/environments/development", readOnly: true)],
              environment: ["SERVICE_TOKEN=\(token)", "JAVA_TOOL_OPTIONS=-XX:+UseZGC -XX:MaxRAMPercentage=75 -Duser.timezone=UTC"],
              labels: ["org.opencontainers.image.source": "https://github.example.com/northwind-industries-holdings/payments-reconciliation-ledger-snapshot-exporter",
                       "tug.x86": "qemu"],
              memoryLimit: 32 << 30, age: 400 * 86_400),
        .stub("\(project)-db-1", image: "postgres:16-alpine", project: project, service: "db", state: .exited(code: 255),
              ports: [.init(host: 54_329, container: 5432)], clock: .shifted(by: 9_000), command: "docker-entrypoint.sh postgres", age: 3_600),
        .stub("a", image: "alpine", command: "sleep infinity", age: 45),
        .stub("only-child", image: "busybox:1.36", project: "solo", service: "only-child", clock: .shifted(by: 45),
              command: "sh -c 'while true; do date; sleep 1; done'", age: 120),
        .stub("mailpit", image: "axllent/mailpit:v1.20", ports: [.init(host: 8025, container: 8025, isWeb: true)], clock: .cannotShift,
              command: "/mailpit", labels: ["tug.clock": "none"], age: 86_400),
    ]

    static let images: [ContainerImage] = [
        .stub("\(registry)/reconciliation-ledger-snapshot-exporter", "2026.12.06-rc.3-7f3a9c1", mb: 2_412, days: 1, arch: "amd64",
              usedBy: ["\(project)-ledger-snapshot-exporter-1"]),
        .stub("postgres", "16-alpine", mb: 276, days: 21, usedBy: ["\(project)-db-1"]),
        .stub("alpine", "latest", mb: 8, days: 1, usedBy: ["a"]),
        .stub("busybox", "1.36", mb: 4, days: 900, usedBy: ["only-child"]),
    ]

    static let volumes: [Volume] = [
        .stub("\(project)_ledger_snapshot_exporter_cache_and_temporary_reconciliation_files", mb: 48_210, days: 400,
              usedBy: ["\(project)-ledger-snapshot-exporter-1"]),
        .stub(Noise.hex("worst-anonymous"), mb: 1, days: 0),
    ]

    static let networks: [Network] = [
        .init(name: "bridge", driver: "bridge", subnet: "172.17.0.0/16", gateway: "172.17.0.1", usedBy: ["a", "mailpit"], isBuiltIn: true),
        .init(name: "\(project)_default", driver: "bridge", subnet: "fd00:dead:beef:cafe::/64", gateway: "fd00:dead:beef:cafe::1",
              usedBy: ["\(project)-ledger-snapshot-exporter-1", "\(project)-db-1"]),
    ]

    static let logLines = [
        "\u{1B}[32mINFO\u{1B}[0m  [main] o.s.b.w.e.tomcat.TomcatWebServer : Tomcat started on port 8080 (http) with context path '/'",
        "\u{1B}[31mERROR\u{1B}[0m reconciliation batch 2026-11 failed: payload=" + String(repeating: "QmF0Y2hQYXlsb2Fk", count: 60),
        "WARN  Ошибка подключения к базе данных, повтор через 5 с",
        "INFO  接続が回復しました (ledger-snapshot-exporter → db:5432)",
        "INFO  wrote snapshot s3://northwind-industries-holdings-payments-reconciliation-ledger-snapshots/2026/12/06/ledger-snapshot-000000000000000000042.parquet",
    ]
}
