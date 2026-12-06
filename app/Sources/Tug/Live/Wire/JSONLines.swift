import Foundation

// Splits a streamed body into newline separated JSON documents.
nonisolated struct JSONLines {
    private var pending: [UInt8] = []

    mutating func feed(_ bytes: [UInt8]) -> [Data] {
        pending += bytes
        var lines: [Data] = []
        var start = pending.startIndex
        while let newline = pending[start...].firstIndex(of: UInt8(ascii: "\n")) {
            if newline > start { lines.append(Data(pending[start..<newline])) }
            start = newline + 1
        }
        pending.removeFirst(start)
        return lines
    }
}
