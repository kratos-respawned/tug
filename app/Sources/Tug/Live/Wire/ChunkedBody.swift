import Foundation

// HTTP/1.1 chunked transfer coding, fed in whatever pieces the socket hands over.
nonisolated struct ChunkedBody {
    private enum Step {
        case size
        case data(left: Int)
        case dataEnd
        case trailer
        case done
    }

    private var step = Step.size
    private var line: [UInt8] = []

    var isDone: Bool { if case .done = step { true } else { false } }

    mutating func feed(_ bytes: ArraySlice<UInt8>) throws(WireError) -> [UInt8] {
        var body: [UInt8] = []
        var index = bytes.startIndex
        while index < bytes.endIndex {
            switch step {
            case .data(let left):
                let end = min(bytes.endIndex, index + left)
                body.append(contentsOf: bytes[index..<end])
                step = left - (end - index) == 0 ? .dataEnd : .data(left: left - (end - index))
                index = end
            case .done:
                return body
            case .size, .dataEnd, .trailer:
                let byte = bytes[index]
                index += 1
                guard byte == UInt8(ascii: "\n") else {
                    guard line.count < 4_096 else { throw .malformed("chunk line too long") }
                    line.append(byte)
                    continue
                }
                if line.last == UInt8(ascii: "\r") { line.removeLast() }
                try endLine()
                line = []
            }
        }
        return body
    }

    private mutating func endLine() throws(WireError) {
        switch step {
        case .size:
            let digits = line.prefix { $0 != UInt8(ascii: ";") }
            guard let size = Int(String(decoding: digits, as: UTF8.self).trimmingCharacters(in: .whitespaces), radix: 16), size >= 0 else {
                throw .malformed("bad chunk size")
            }
            step = size == 0 ? .trailer : .data(left: size)
        case .dataEnd:
            guard line.isEmpty else { throw .malformed("chunk longer than its size") }
            step = .size
        case .trailer:
            if line.isEmpty { step = .done }
        case .data, .done:
            break
        }
    }
}

nonisolated enum WireError: Error, Equatable, CustomStringConvertible {
    case malformed(String)
    case closedEarly

    var description: String {
        switch self {
        case .malformed(let what): "The engine sent a reply Tug cannot read (\(what))."
        case .closedEarly: "The engine closed the connection mid reply."
        }
    }
}
