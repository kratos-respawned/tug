import Foundation

enum StubCrowd {
    private static let projects = [
        "billing", "ledger", "search", "checkout", "notifications", "reports", "identity", "inventory", "shipping",
        "analytics", "media", "chat", "payments", "catalog", "pricing", "reviews", "loyalty", "support", "scheduler",
        "exports", "gateway", "audit", "onboarding", "feeds", "recommendations", "geo",
    ]
    private static let services: [(name: String, image: String, port: Int?)] = [
        ("api", "node:22-alpine", 3000), ("worker", "node:22-alpine", nil), ("db", "postgres:16-alpine", 5432),
        ("redis", "redis:7-alpine", 6379), ("web", "nginx:1.27-alpine", 80), ("queue", "rabbitmq:3.13-management", 5672),
        ("cron", "node:22-alpine", nil), ("search", "elasticsearch:8.15.0", 9200),
    ]

    static var containers: [Container] {
        var random = SeededRandom("crowd")
        var all = StubStack.containers
        for (index, project) in projects.enumerated() {
            let clock: ContainerClock = index % 7 == 3 ? .shifted(by: -Double(index % 3 + 1) * 86_400 * 7) : .followsMac
            for (number, service) in services.enumerated() {
                let stopped = Int.random(in: 0..<10, using: &random) == 0
                let isWeb = service.name == "web" || service.name == "api"
                let ports = service.port.map { [PublishedPort(host: 20_000 + index * 20 + number, container: $0, isWeb: isWeb)] } ?? []
                all.append(.stub("\(project)-\(service.name)-1", image: service.image, project: project, service: service.name,
                                 state: stopped ? .exited(code: 137) : .running,
                                 ports: ports,
                                 clock: clock, platform: service.name == "search" && index % 5 == 0 ? .x86(running: .qemu, nextStart: .qemu) : .arm64,
                                 command: service.name == "db" ? "docker-entrypoint.sh postgres" : "npm start",
                                 age: Double(index + 1) * 3_600))
            }
        }
        return all
    }
}
