import AppKit
import Testing
@testable import tugapp
import TugCore
import TugWire

@MainActor
struct KeyCodesTests {
    private func keys(_ events: [MacKey], appKeys: Settings.AppKeys = .mac, isISO: Bool = false) -> [String] {
        var translator = KeyTranslator(appKeys: appKeys, isISO: isISO)
        return events.flatMap { translator.translate($0) ?? [] }.map { message in
            guard case .key(let code, let pressed) = message else { return "\(message)" }
            return "\(pressed ? "+" : "-")\(code)"
        }
    }

    private let command: NSEvent.ModifierFlags = [.command, NSEvent.ModifierFlags(rawValue: 0x08)]
    private let control: NSEvent.ModifierFlags = [.control, NSEvent.ModifierFlags(rawValue: 0x01)]
    private let option: NSEvent.ModifierFlags = [.option, NSEvent.ModifierFlags(rawValue: 0x20)]

    @Test func `Cmd+C reaches a Linux app as Ctrl+C`() {
        let events: [MacKey] = [.flagsChanged(code: 0x37, flags: command), .down(code: 0x08, flags: command), .up(code: 0x08),
                                .flagsChanged(code: 0x37, flags: [])]
        #expect(keys(events) == ["+29", "+46", "-46", "-29"])
        #expect(keys(events, appKeys: .linux) == ["+125", "+46", "-46", "-125"])
    }

    @Test func `Ctrl+C stays Ctrl+C in both key modes`() {
        let events: [MacKey] = [.flagsChanged(code: 0x3B, flags: control), .down(code: 0x08, flags: control), .up(code: 0x08),
                                .flagsChanged(code: 0x3B, flags: [])]
        #expect(keys(events) == ["+29", "+46", "-46", "-29"])
        #expect(keys(events, appKeys: .linux) == ["+29", "+46", "-46", "-29"])
    }

    @Test func `Option is Alt and its characters are left to the guest layout`() {
        let events: [MacKey] = [.flagsChanged(code: 0x3A, flags: option), .down(code: 0x0E, flags: option), .up(code: 0x0E),
                                .flagsChanged(code: 0x3A, flags: [])]
        #expect(keys(events) == ["+56", "+18", "-18", "-56"])
    }

    @Test func `a dead key and the letter after it go as two plain key presses`() {
        let events: [MacKey] = [.down(code: 0x18, flags: []), .up(code: 0x18), .down(code: 0x0E, flags: []), .up(code: 0x0E)]
        #expect(keys(events) == ["+13", "-13", "+18", "-18"])
    }

    @Test func `the Mac keeps Cmd+Q, and its release, for its own menu`() {
        var translator = KeyTranslator(appKeys: .mac, isISO: false)
        _ = translator.translate(.flagsChanged(code: 0x37, flags: command))
        #expect(translator.translate(.down(code: 0x0C, flags: command)) == nil)
        #expect(translator.translate(.up(code: 0x0C)) == nil)
    }

    @Test func `Cmd+W reaches a Linux app as Ctrl+W, and stays with the Mac for an Android window`() {
        var translator = KeyTranslator(appKeys: .mac, isISO: false)
        _ = translator.translate(.flagsChanged(code: 0x37, flags: command))
        #expect(translator.translate(.down(code: 0x0D, flags: command)) == [.key(code: 17, pressed: true)])
        _ = translator.translate(.up(code: 0x0D))
        #expect(translator.translate(.down(code: 0x0D, flags: command), keepingClose: true) == nil)
        #expect(translator.translate(.up(code: 0x0D)) == nil)
    }

    @Test func `a Command held before the window had focus still arrives as Ctrl`() {
        #expect(keys([.down(code: 0x08, flags: command), .up(code: 0x08)]) == ["+29", "+46", "-46"])
    }

    @Test func `on ISO keyboards the keys beside 1 and beside left Shift swap back`() {
        #expect(keys([.down(code: 0x0A, flags: [])], isISO: true) == ["+41"])
        #expect(keys([.down(code: 0x32, flags: [])], isISO: true) == ["+86"])
        #expect(keys([.down(code: 0x32, flags: [])]) == ["+41"])
    }

    @Test func `losing focus releases every key still held`() {
        var translator = KeyTranslator(appKeys: .mac, isISO: false)
        _ = translator.translate(.flagsChanged(code: 0x37, flags: command))
        _ = translator.translate(.down(code: 0x08, flags: command))
        #expect(translator.releaseAll() == [.key(code: 46, pressed: false), .key(code: 29, pressed: false)])
        #expect(translator.modifiers == Modifiers())
    }
}
