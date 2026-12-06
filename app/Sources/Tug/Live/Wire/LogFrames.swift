import Foundation

nonisolated struct RawLogLine: Equatable {
    var isStandardError: Bool
    var bytes: [UInt8]
    var droppedBytes = 0
}

// Docker's log body: 8 byte frame heads naming stdout or stderr when the container has no TTY, plain bytes when it has one.
// Lines longer than `longestLine` keep their start, so one huge line cannot fill memory.
nonisolated struct LogFrames {
    static let longestLine = 16 << 10

    private let isMultiplexed: Bool
    private var frameHead: [UInt8] = []
    private var frameLeft = 0
    private var frameIsStandardError = false
    private var output = Partial()
    private var errors = Partial()

    init(isMultiplexed: Bool) {
        self.isMultiplexed = isMultiplexed
    }

    mutating func feed(_ bytes: ArraySlice<UInt8>) -> [RawLogLine] {
        guard isMultiplexed else { return output.split(bytes, isStandardError: false) }
        var lines: [RawLogLine] = []
        var rest = bytes
        while !rest.isEmpty {
            if frameLeft > 0 {
                let payload = rest.prefix(frameLeft)
                rest = rest.dropFirst(payload.count)
                frameLeft -= payload.count
                lines += frameIsStandardError ? errors.split(payload, isStandardError: true) : output.split(payload, isStandardError: false)
                continue
            }
            let needed = 8 - frameHead.count
            frameHead += rest.prefix(needed)
            rest = rest.dropFirst(needed)
            guard frameHead.count == 8 else { break }
            frameIsStandardError = frameHead[0] == 2
            frameLeft = frameHead[4...].reduce(0) { $0 << 8 | Int($1) }
            frameHead = []
        }
        return lines
    }

    mutating func finish() -> [RawLogLine] {
        [output.rest(isStandardError: false), errors.rest(isStandardError: true)].compactMap { $0 }
    }

    private struct Partial {
        var bytes: [UInt8] = []
        var dropped = 0

        mutating func split(_ chunk: ArraySlice<UInt8>, isStandardError: Bool) -> [RawLogLine] {
            var lines: [RawLogLine] = []
            var rest = chunk
            while let newline = rest.firstIndex(of: UInt8(ascii: "\n")) {
                keep(rest[..<newline])
                lines.append(RawLogLine(isStandardError: isStandardError, bytes: bytes, droppedBytes: dropped))
                bytes = []
                dropped = 0
                rest = rest[(newline + 1)...]
            }
            keep(rest)
            return lines
        }

        mutating func rest(isStandardError: Bool) -> RawLogLine? {
            guard !bytes.isEmpty else { return nil }
            defer { bytes = []; dropped = 0 }
            return RawLogLine(isStandardError: isStandardError, bytes: bytes, droppedBytes: dropped)
        }

        private mutating func keep(_ piece: ArraySlice<UInt8>) {
            let room = max(0, LogFrames.longestLine - bytes.count)
            bytes += piece.prefix(room)
            dropped += max(0, piece.count - room)
        }
    }
}
