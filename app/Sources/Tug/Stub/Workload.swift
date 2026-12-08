import Foundation

enum Workload {
    case postgres, redis, rabbitmq, kafka, pgadmin, redisCommander, sqlServer, mailpit, nginx, node, other

    init(image: String) {
        let name = image.split(separator: ":").first.map(String.init) ?? image
        self = switch name.split(separator: "/").last ?? "" {
        case "postgres": .postgres
        case "redis": .redis
        case "rabbitmq": .rabbitmq
        case "kafka": .kafka
        case "pgadmin4": .pgadmin
        case "redis-commander": .redisCommander
        case "server": .sqlServer
        case "mailpit": .mailpit
        case "nginx": .nginx
        case "node": .node
        default: .other
        }
    }

    var cpu: ClosedRange<Double> {
        switch self {
        case .postgres: 0.4...7
        case .redis: 0.2...1.6
        case .rabbitmq: 1.5...6
        case .kafka: 2...14
        case .pgadmin: 0.1...2.5
        case .redisCommander: 0.1...1.2
        case .sqlServer: 6...28
        case .mailpit: 0...0.6
        case .nginx: 0...0.4
        case .node: 0.5...9
        case .other: 0.1...3
        }
    }

    var memoryMiB: ClosedRange<Double> {
        switch self {
        case .postgres: 150...215
        case .redis: 9...14
        case .rabbitmq: 128...160
        case .kafka: 540...690
        case .pgadmin: 210...260
        case .redisCommander: 58...72
        case .sqlServer: 780...910
        case .mailpit: 18...24
        case .nginx: 6...9
        case .node: 90...180
        case .other: 20...60
        }
    }

    func line(_ random: inout SeededRandom) -> (text: String, isError: Bool) {
        let options = lines
        let port = Int.random(in: 49_200...61_000, using: &random)
        let number = Int.random(in: 2...480, using: &random)
        let millis = String(format: "%.3f", Double.random(in: 0.2...42, using: &random))
        let pick = options[Int.random(in: 0..<options.count, using: &random)]
        let text = pick
            .replacingOccurrences(of: "{port}", with: "\(port)")
            .replacingOccurrences(of: "{n}", with: "\(number)")
            .replacingOccurrences(of: "{ms}", with: millis)
        return (text, text.contains("ERROR") || text.contains("Error") || text.contains("WARN"))
    }

    private var lines: [String] {
        switch self {
        case .postgres: [
            "[68] LOG:  checkpoint starting: time",
            "[68] LOG:  checkpoint complete: wrote {n} buffers (0.3%); 0 WAL file(s) added, 0 removed, 0 recycled; write=4.112 s, sync=0.003 s, total=4.131 s",
            "[{n}] LOG:  connection received: host=172.18.0.1 port={port}",
            "[{n}] LOG:  connection authorized: user=shop_dev database=shop_dev application_name=node-postgres",
            "[{n}] LOG:  duration: {ms} ms  statement: SELECT id, status FROM invoices WHERE due_on < $1",
            "[{n}] LOG:  disconnection: session time: 0:00:02.113 user=shop_dev database=shop_dev host=172.18.0.1 port={port}",
            "[{n}] LOG:  automatic vacuum of table \"shop_dev.public.events\": index scans: 1",
            "[{n}] WARN:  there is no transaction in progress",
        ]
        case .redis: [
            "1:M * 100 changes in 300 seconds. Saving...",
            "1:M * Background saving started by pid {n}",
            "{n}:C * DB saved on disk",
            "{n}:C * Fork CoW for RDB: current 0 MB, peak 0 MB, average 0 MB",
            "1:M * Background saving terminated with success",
        ]
        case .rabbitmq: [
            "[info] <0.{n}.0> accepting AMQP connection 172.18.0.1:{port} -> 172.18.0.4:5672",
            "[info] <0.{n}.0> connection 172.18.0.1:{port} -> 172.18.0.4:5672: user 'guest' authenticated and granted access to vhost '/'",
            "[info] <0.{n}.0> closing AMQP connection 172.18.0.1:{port} -> 172.18.0.4:5672, vhost: '/', user: 'guest'",
            "[warning] <0.{n}.0> client unexpectedly closed TCP connection",
        ]
        case .kafka: [
            "INFO [GroupCoordinator 1]: Stabilized group invoice-sync generation {n} (__consumer_offsets-12) with 1 members (kafka.coordinator.group.GroupCoordinator)",
            "INFO [ProducerStateManager partition=orders.created-0] Wrote producer snapshot at offset {n} with 0 producer ids in 3 ms. (kafka.log.ProducerStateManager)",
            "INFO [LocalLog partition=orders.created-0, dir=/var/lib/kafka/data] Rolled new log segment at offset {n} in 2 ms. (kafka.log.LocalLog)",
            "INFO [UnifiedLog partition=audit.trail-0, dir=/var/lib/kafka/data] Incremented log start offset to {n} due to SegmentDeletion (kafka.log.UnifiedLog)",
            "INFO [Controller id=1] Processed 0 metadata records in {ms} ms (kafka.server.metadata)",
        ]
        case .pgadmin: [
            "172.18.0.1 - - \"GET /misc/ping HTTP/1.1\" 200 4 \"-\" \"Mozilla/5.0\"",
            "172.18.0.1 - - \"POST /sqleditor/query_tool/start/{n} HTTP/1.1\" 200 217 \"-\" \"Mozilla/5.0\"",
            "172.18.0.1 - - \"GET /browser/server/obj/1/1 HTTP/1.1\" 200 1281 \"-\" \"Mozilla/5.0\"",
        ]
        case .redisCommander: [
            "GET /apiv2/server/info 200 {ms} ms - 2241",
            "GET /apiv2/keys/local/0/session:* 200 {ms} ms - 412",
            "connected to redis at redis:6379",
        ]
        case .sqlServer: [
            "spid{n}      Login succeeded for user 'sa'. Connection made using SQL Server authentication. [CLIENT: 172.17.0.1]",
            "spid{n}      Starting up database 'reports'.",
            "spid{n}      Parallel redo is shutdown for database 'reports' with worker pool size [6].",
            "spid{n}      CHECKDB for database 'reports' finished without errors on 2026-11-30 00:00:01. This is an informational message only.",
        ]
        case .mailpit: [
            "[smtpd] accepted message from <noreply@core.local> to <someone@example.test>",
            "[http] GET /api/v1/messages 200 {ms}ms",
            "[db] saved message {n} (14 kB)",
        ]
        case .nginx: [
            "172.17.0.1 - - \"GET / HTTP/1.1\" 200 615 \"-\" \"curl/8.7.1\"",
            "172.17.0.1 - - \"GET /favicon.ico HTTP/1.1\" 404 153 \"-\" \"Mozilla/5.0\"",
        ]
        case .node: [
            "info  GET /health 200 {ms}ms",
            "info  POST /invoices/close 202 {ms}ms",
            "info  closing month 2026-11: {n} invoices",
            "info  job reminders.send finished, {n} sent",
            "warn  slow query took {ms}ms: SELECT * FROM invoices WHERE month = $1",
        ]
        case .other: [
            "ready",
            "tick {n}",
        ]
        }
    }
}
