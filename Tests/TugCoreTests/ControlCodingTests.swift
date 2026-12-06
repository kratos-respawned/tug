import Foundation
import Testing
@testable import TugCore

struct ControlCodingTests {
    nonisolated static let requests: [ControlRequest] = [
        .status, .stop, .watch, .docker,
        .clock("-30d", of: .container("shop-db-1")),
        .clock("2026-01-01T09:00:00+05:30", of: .project("shop")),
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
}
