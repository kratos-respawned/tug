import Foundation
import Testing
@testable import tugvm

struct GuestToolsTests {
    // tug-guest's own test in guest/vmtools/message reads the same files.
    static let fixtures = URL(filePath: #filePath).deletingLastPathComponent().appending(path: "../../guest/vmtools/message/testdata")

    @Test func `the helper reads what tug-guest sends and sends what it reads`() throws {
        let hello = try Data(contentsOf: Self.fixtures.appending(path: "hello.json"))
        #expect(try JSONDecoder().decode(GuestHello.self, from: hello) == GuestHello(version: "1"))
        let notice = try Data(contentsOf: Self.fixtures.appending(path: "notice.json"))
        #expect(try GuestNotice(home: "/Users/kratos", time: 1796648400123456789).line() == notice)
    }
}
