import Testing
@testable import Tug

struct ClockWordsTests {
    nonisolated static let cases: [(offset: Double, words: String, short: String)] = [
        (0, "In step with the Mac", "0"),
        (0.4, "In step with the Mac", "0"),
        (-30 * 86_400, "30 days behind", "−30d"),
        (86_400, "1 day ahead", "+1d"),
        (-3_600, "1 hour behind", "−1h"),
        (36 * 3_600, "1 day 12 hours ahead", "+1d 12h"),
        (-(30 * 86_400 + 6 * 3_600 + 59 * 60 + 12), "30 days 6 hours behind", "−30d 6h"),
        (86_400 + 300, "1 day ahead", "+1d"),
        (90 * 60, "1 hour 30 minutes ahead", "+1h 30m"),
        (-45, "45 seconds behind", "−45s"),
    ]

    @Test(arguments: cases)
    func `offsets read in plain words`(offset: Double, words: String, short: String) {
        #expect(ClockWords.offset(offset) == words)
        #expect(ClockWords.short(offset) == short)
    }
}
