import Testing
@testable import Tug

struct ClockWordsTests {
    @Test(arguments: [
        (0.0, "In step with the Mac", "0"),
        (0.4, "In step with the Mac", "0"),
        (-30 * 86_400.0, "30 days behind", "−30d"),
        (86_400.0, "1 day ahead", "+1d"),
        (-3_600.0, "1 hour behind", "−1h"),
        (36 * 3_600.0, "1 day 12 hours ahead", "+1d 12h"),
        (-(30 * 86_400.0 + 6 * 3_600 + 59 * 60 + 12), "30 days 6 hours behind", "−30d 6h"),
        (86_400.0 + 300, "1 day ahead", "+1d"),
        (90 * 60.0, "1 hour 30 minutes ahead", "+1h 30m"),
        (-45.0, "45 seconds behind", "−45s"),
    ])
    func `offsets read in plain words`(offset: Double, words: String, short: String) {
        #expect(ClockWords.offset(offset) == words)
        #expect(ClockWords.short(offset) == short)
    }
}
