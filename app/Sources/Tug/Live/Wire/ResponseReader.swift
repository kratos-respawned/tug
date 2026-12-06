import Foundation

nonisolated struct ResponseHead: Sendable, Equatable {
    var status: Int
    var headers: [String: String]

    func header(_ name: String) -> String? { headers[name.lowercased()] }
}

// Splits one HTTP/1.1 response into its head and its decoded body.
nonisolated struct ResponseReader {
    enum Part: Equatable, Sendable {
        case head(ResponseHead)
        case body([UInt8])
        case end
    }

    private enum Body {
        case length(left: Int)
        case chunked(ChunkedBody)
        case untilClose
    }

    private var head: [UInt8] = []
    private var body: Body?
    private var ended = false

    mutating func feed(_ bytes: ArraySlice<UInt8>) throws(WireError) -> [Part] {
        guard !ended else { return [] }
        var parts: [Part] = []
        var rest = bytes
        if body == nil {
            guard let split = splitHead(from: &rest) else { return [] }
            parts.append(.head(split))
            if body == nil { return parts + [end()] }
        }
        switch body {
        case .length(let left):
            let taken = rest.prefix(left)
            if !taken.isEmpty { parts.append(.body(Array(taken))) }
            body = .length(left: left - taken.count)
            if left - taken.count == 0 { parts.append(end()) }
        case .chunked(var chunks):
            let decoded = try chunks.feed(rest)
            body = .chunked(chunks)
            if !decoded.isEmpty { parts.append(.body(decoded)) }
            if chunks.isDone { parts.append(end()) }
        case .untilClose:
            if !rest.isEmpty { parts.append(.body(Array(rest))) }
        case nil:
            break
        }
        return parts
    }

    mutating func finish() throws(WireError) -> [Part] {
        guard !ended else { return [] }
        guard case .untilClose = body else { throw .closedEarly }
        return [end()]
    }

    private mutating func end() -> Part {
        ended = true
        return .end
    }

    private mutating func splitHead(from rest: inout ArraySlice<UInt8>) -> ResponseHead? {
        let marker = Array("\r\n\r\n".utf8)
        let start = head.count
        head.append(contentsOf: rest)
        guard let found = head.firstRange(of: marker) else { return nil }
        rest = rest.dropFirst(found.upperBound - start)
        let lines = String(decoding: head[..<found.lowerBound], as: UTF8.self).components(separatedBy: "\r\n")
        let status = lines.first.flatMap { Int($0.split(separator: " ").dropFirst().first ?? "") } ?? 0
        var headers: [String: String] = [:]
        for line in lines.dropFirst() {
            guard let colon = line.firstIndex(of: ":") else { continue }
            headers[line[..<colon].lowercased()] = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
        }
        let response = ResponseHead(status: status, headers: headers)
        if status == 204 || status == 304 || (100..<200).contains(status) {
            body = nil
        } else if response.header("transfer-encoding")?.lowercased().contains("chunked") == true {
            body = .chunked(ChunkedBody())
        } else if let length = response.header("content-length").flatMap(Int.init) {
            body = length == 0 ? nil : .length(left: length)
        } else {
            body = .untilClose
        }
        head = []
        return response
    }
}
