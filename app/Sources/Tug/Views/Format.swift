import Foundation

enum Format {
    static func bytes(_ count: Int64) -> String {
        count.formatted(.byteCount(style: .memory, spellsOutZero: false))
    }

    // Decimal, as Docker and Finder count disk space.
    static func diskSize(_ count: Int64) -> String {
        count.formatted(.byteCount(style: .file, spellsOutZero: false))
    }

    static func percent(_ value: Double) -> String {
        value < 10 ? String(format: "%.1f%%", value) : String(format: "%.0f%%", value)
    }

    static func rate(_ megabytesPerSecond: Double) -> String {
        megabytesPerSecond < 1 ? String(format: "%.0f KB/s", megabytesPerSecond * 1_024) : String(format: "%.1f MB/s", megabytesPerSecond)
    }

    static func age(_ date: Date) -> String {
        date.formatted(.relative(presentation: .named, unitsStyle: .wide))
    }

    static func count(_ number: Int, _ noun: String) -> String {
        "\(number) \(noun)\(number == 1 ? "" : "s")"
    }
}
