import Foundation
import Testing
@testable import Tug

// Captured from a real dockerd behind tugd (names changed, lengths kept), fed in the odd pieces a socket hands over.
struct WireTests {
    nonisolated static let pieceSizes = [1, 2, 3, 7, 8, 9, 13, 64, 509, 4_096, 1 << 20]

    @Test(arguments: pieceSizes)
    func `a chunked event stream comes out byte for byte however it is split`(pieceSize: Int) throws {
        let parts = try read(fixture("events.http"), in: pieceSize)
        #expect(parts.first == .head(ResponseHead(status: 200, headers: parts.head?.headers ?? [:])))
        #expect(parts.head?.header("Transfer-Encoding") == "chunked")
        #expect(try parts.body == fixture("events-body.jsonl"))
        #expect(parts.last == .end)
    }

    @Test(arguments: pieceSizes)
    func `a log stream gives every line from the right stream however its frames are split`(pieceSize: Int) throws {
        let parts = try read(fixture("logs.http"), in: pieceSize)
        #expect(parts.head?.header("content-type") == "application/vnd.docker.multiplexed-stream")
        var frames = LogFrames(isMultiplexed: true)
        var lines: [RawLogLine] = []
        for piece in pieces(of: parts.body, size: pieceSize) { lines += frames.feed(piece[...]) }
        lines += frames.finish()
        let shown = lines.map { ($0.isStandardError ? "err " : "out ") + String(decoding: $0.bytes, as: UTF8.self) }
        let expected = String(decoding: try fixture("logs-lines.txt"), as: UTF8.self).split(separator: "\n", omittingEmptySubsequences: false).dropLast()
        #expect(shown == expected.map(String.init))
    }

    @Test func `a body that ends before its chunks do is an error, not a short reply`() throws {
        var reader = ResponseReader()
        let cut = try fixture("events.http").dropLast(40)
        _ = try reader.feed(Array(cut)[...])
        #expect(throws: WireError.closedEarly) { try reader.finish() }
    }

    @Test func `a reply with a length stops at it, and one without ends at the close`() throws {
        var sized = ResponseReader()
        let head = Array("HTTP/1.1 404 Not Found\r\nContent-Length: 5\r\n\r\nhello, and the next reply".utf8)
        #expect(try sized.feed(head[...]) == [.head(ResponseHead(status: 404, headers: ["content-length": "5"])), .body(Array("hello".utf8)), .end])

        var open = ResponseReader()
        #expect(try open.feed(Array("HTTP/1.1 200 OK\r\n\r\nab".utf8)[...]) == [.head(ResponseHead(status: 200, headers: [:])), .body(Array("ab".utf8))])
        #expect(try open.finish() == [.end])
    }

    @Test func `a huge line keeps its start and says how much was cut, and the next line is whole`() {
        var frames = LogFrames(isMultiplexed: false)
        let huge = [UInt8](repeating: UInt8(ascii: "x"), count: LogFrames.longestLine * 3)
        var lines = frames.feed((huge + Array("\nnext\n".utf8))[...])
        lines += frames.finish()
        #expect(lines.count == 2)
        #expect(lines[0].bytes.count == LogFrames.longestLine)
        #expect(lines[0].droppedBytes == LogFrames.longestLine * 2)
        #expect(lines[1] == RawLogLine(isStandardError: false, bytes: Array("next".utf8)))
    }

    @Test func `binary and terminal escapes become plain text, and Docker's timestamp is read`() throws {
        let raw = Array("2026-12-06T08:55:59.250000000Z \u{1B}[1;31mred\u{1B}[0m\u{00}\u{07} ok\t".utf8) + [0xFF, 0xFE]
        let line = LogLineReader.line(RawLogLine(isStandardError: true, bytes: raw), id: 7)
        #expect(line.text == "red ok\t\u{FFFD}\u{FFFD}")
        #expect(line.time == Date(timeIntervalSince1970: 1_796_547_359.25))
        #expect(line.id == 7)
    }

    private func fixture(_ name: String) throws -> Data {
        let url = try #require(Bundle.module.url(forResource: "Fixtures/" + name, withExtension: nil))
        return try Data(contentsOf: url)
    }

    private func pieces(of data: Data, size: Int) -> [[UInt8]] {
        stride(from: 0, to: data.count, by: size).map { Array(data[$0..<min($0 + size, data.count)]) }
    }

    private func read(_ data: Data, in size: Int) throws -> [ResponseReader.Part] {
        var reader = ResponseReader()
        var parts: [ResponseReader.Part] = []
        for piece in pieces(of: data, size: size) { parts += try reader.feed(piece[...]) }
        return parts
    }
}

private extension [ResponseReader.Part] {
    var head: ResponseHead? {
        for part in self { if case .head(let head) = part { return head } }
        return nil
    }

    var body: Data {
        Data(flatMap { part -> [UInt8] in if case .body(let bytes) = part { bytes } else { [] } })
    }
}
