import Foundation
import Testing
@testable import TugCore

struct ControlCodingTests {
    nonisolated static let requests: [ControlRequest] = [
        .status, .stop, .watch, .docker,
        .clock("-30d", of: .container("shop-db-1")),
        .clock("2026-01-01T09:00:00+05:30", of: .project("shop")),
        .app(.run(AppLaunch(image: "tug-gui-test", command: ["foot", "-e", "date"], clock: "-30d"))), .app(.windows), .app(.stop("s1")),
        .app(.launch(machine: "dev", desktop: "org.gimp.GIMP")), .app(.launch(machine: "dev", desktop: "com.jetbrains.goland", x11Scale: "native")),
        .android(.view(name: "android", url: "https://example.com/a%20b")),
        .android(.install(session: "s1", file: "file:///Users/me/My%20Apps/app.apk")), .android(.delete("work")),
    ]

    @Test(arguments: requests)
    func `every request survives the trip through one line`(request: ControlRequest) throws {
        let line = request.line
        #expect(line.last == UInt8(ascii: "\n"))
        #expect(line.dropLast().contains(UInt8(ascii: "\n")) == false)
        #expect(try JSONDecoder().decode(ControlRequest.self, from: line) == request)
    }

    @Test func `a project clock is not read as a container clock`() throws {
        let line = Data(#"{"version":1,"request":"clock","time":"reset","project":"shop"}"#.utf8)
        #expect(try JSONDecoder().decode(ControlRequest.self, from: line) == .clock("reset", of: .project("shop")))
    }

    @Test func `a request from a newer client is refused, not guessed`() {
        let line = Data(#"{"version":2,"request":"status"}"#.utf8)
        #expect(throws: DecodingError.self) { try JSONDecoder().decode(ControlRequest.self, from: line) }
    }

    @Test func `events come back as what they announce`() throws {
        for event in [ControlEvent.running(0), .running(12), .clocksChanged] {
            let reply = try JSONDecoder().decode(ControlReply.self, from: ControlReply(event: event).line)
            #expect(reply.event == event)
        }
        #expect(try JSONDecoder().decode(ControlReply.self, from: ControlReply(notes: ["x"]).line).event == nil)
    }

    @Test func `a status from a tugd without the newer fields still reads`() throws {
        let old = #"{"version":1,"status":{"startedAt":786000000,"cpus":4,"hostMemoryBytes":1,"cpuPercent":0.5,"#
            + #""guestMemoryTotal":2,"guestMemoryAvailable":1,"translator":"FEX","containers":[]}}"#
        let status = try #require(try JSONDecoder().decode(ControlReply.self, from: Data(old.utf8)).status)
        #expect(status.cpus == 4)
        #expect(status.subnet == nil)
        #expect(status.settings == nil)
    }

    @Test func `tug status --json says whether the VM runs and gives readable dates`() throws {
        #expect(ControlReply(vm: .stopped).readable == #"{"version":1,"vm":"stopped"}"#)

        let status = Status(startedAt: Date(timeIntervalSince1970: 1_796_000_000), cpus: 4, hostMemoryBytes: 1, cpuPercent: 0.5,
                            guestMemoryTotal: 2, guestMemoryAvailable: 1, translator: "FEX",
                            containers: [.init(name: "shop-db-1", image: "postgres", label: "-30d", offsetSeconds: -2_592_000, translator: nil)])
        let running = ControlReply(vm: .running, status: status).readable
        let fields = try #require(try JSONSerialization.jsonObject(with: Data(running.utf8)) as? [String: Any])
        #expect(fields["vm"] as? String == "running")
        #expect((fields["status"] as? [String: Any])?["startedAt"] as? String == "2026-11-30T00:53:20Z")
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        #expect(try decoder.decode(ControlReply.self, from: Data(running.utf8)).status == status)
    }
}
