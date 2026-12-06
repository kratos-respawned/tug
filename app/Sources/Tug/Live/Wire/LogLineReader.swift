import Foundation

// Turns raw log bytes into lines a text view can show: Docker's timestamp read, terminal escapes and control bytes gone.
nonisolated enum LogLineReader {
    static func line(_ raw: RawLogLine, id: Int) -> LogLine {
        var bytes = raw.bytes[...]
        var time = Date.now
        if let space = bytes.firstIndex(of: UInt8(ascii: " ")), let stamp = timestamp(bytes[..<space]) {
            time = stamp
            bytes = bytes[(space + 1)...]
        }
        var text = String(decoding: printable(bytes), as: UTF8.self)
        if raw.droppedBytes > 0 { text += "  … \(raw.droppedBytes) more bytes" }
        return LogLine(id: id, time: time, text: text, isError: looksLikeError(text))
    }

    // RFC 3339 with nanoseconds, as Docker writes it: 2026-12-06T08:55:59.410388625Z
    static func timestamp(_ bytes: ArraySlice<UInt8>) -> Date? {
        let digits = Array(bytes)
        guard digits.count >= 20, digits[4] == UInt8(ascii: "-"), digits[10] == UInt8(ascii: "T"), digits.last == UInt8(ascii: "Z") else {
            return nil
        }
        func number(_ start: Int, _ length: Int) -> Int? {
            var value = 0
            for byte in digits[start..<(start + length)] {
                guard (48...57).contains(byte) else { return nil }
                value = value * 10 + Int(byte - 48)
            }
            return value
        }
        guard let year = number(0, 4), let month = number(5, 2), let day = number(8, 2),
              let hour = number(11, 2), let minute = number(14, 2), let second = number(17, 2) else { return nil }
        var parts = tm(tm_sec: Int32(second), tm_min: Int32(minute), tm_hour: Int32(hour), tm_mday: Int32(day), tm_mon: Int32(month - 1),
                       tm_year: Int32(year - 1900), tm_wday: 0, tm_yday: 0, tm_isdst: 0, tm_gmtoff: 0, tm_zone: nil)
        var fraction = 0.0
        if digits[19] == UInt8(ascii: ".") {
            var scale = 0.1
            for byte in digits[20..<(digits.count - 1)] where (48...57).contains(byte) {
                fraction += Double(byte - 48) * scale
                scale /= 10
            }
        }
        return Date(timeIntervalSince1970: Double(timegm(&parts)) + fraction)
    }

    private static func printable(_ bytes: ArraySlice<UInt8>) -> [UInt8] {
        var kept: [UInt8] = []
        kept.reserveCapacity(bytes.count)
        var index = bytes.startIndex
        while index < bytes.endIndex {
            let byte = bytes[index]
            index += 1
            if byte == 0x1B {
                index = escapeEnd(bytes, from: index)
            } else if byte >= 0x20 && byte != 0x7F || byte == UInt8(ascii: "\t") {
                kept.append(byte)
            }
        }
        return kept
    }

    private static func escapeEnd(_ bytes: ArraySlice<UInt8>, from start: Int) -> Int {
        guard start < bytes.endIndex, bytes[start] == UInt8(ascii: "[") else { return min(start + 1, bytes.endIndex) }
        var index = start + 1
        while index < bytes.endIndex, !(0x40...0x7E).contains(bytes[index]) { index += 1 }
        return min(index + 1, bytes.endIndex)
    }

    private static func looksLikeError(_ text: String) -> Bool {
        let lowered = text.prefix(400).lowercased()
        return ["error", "fatal", "panic", "exception", "traceback"].contains { lowered.contains($0) }
    }
}
