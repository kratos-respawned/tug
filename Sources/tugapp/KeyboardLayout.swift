import AppKit
import Carbon
import TugWire

// The xkb layout the guest should use for the Mac's current keyboard input source.
enum KeyboardLayout {
    static var current: HostHello.Keyboard {
        let (layout, variant) = xkb(for: inputSourceID)
        return HostHello.Keyboard(layout: layout, variant: variant, repeatDelay: Int(NSEvent.keyRepeatDelay * 1000),
                                  repeatRate: Int((1 / max(NSEvent.keyRepeatInterval, 0.01)).rounded()))
    }

    static var isISO: Bool {
        KBGetLayoutType(Int16(LMGetKbdType())) == kKeyboardISO
    }

    static func xkb(for inputSourceID: String) -> (layout: String, variant: String) {
        let name = inputSourceID.replacingOccurrences(of: "com.apple.keylayout.", with: "")
        return layouts[name] ?? ("us", "")
    }

    private static var inputSourceID: String {
        let source = TISCopyCurrentKeyboardLayoutInputSource().takeRetainedValue()
        guard let id = TISGetInputSourceProperty(source, kTISPropertyInputSourceID) else { return "" }
        return Unmanaged<CFString>.fromOpaque(id).takeUnretainedValue() as String
    }

    private static let layouts: [String: (String, String)] = [
        "US": ("us", ""), "ABC": ("us", ""), "USInternational-PC": ("us", "intl"), "Dvorak": ("us", "dvorak"),
        "Colemak": ("us", "colemak"), "British": ("gb", "mac"), "British-PC": ("gb", ""), "Irish": ("ie", ""),
        "German": ("de", "mac"), "Austrian": ("at", "mac"), "Swiss German": ("ch", "de_mac"), "Swiss French": ("ch", "fr_mac"),
        "French": ("fr", "mac"), "French-PC": ("fr", ""), "Belgian": ("be", ""), "Italian": ("it", "mac"), "Italian-Pro": ("it", "mac"),
        "Spanish": ("es", "mac"), "Spanish-ISO": ("es", "mac"), "Portuguese": ("pt", "mac"), "Brazilian": ("br", ""),
        "Brazilian-ABNT2": ("br", ""), "Danish": ("dk", "mac"), "Norwegian": ("no", "mac"), "Swedish-Pro": ("se", "mac"),
        "Swedish": ("se", "mac"), "Finnish": ("fi", "mac"), "Dutch": ("nl", ""), "Polish": ("pl", ""), "PolishPro": ("pl", ""),
        "Czech": ("cz", ""), "Czech-QWERTY": ("cz", "qwerty"), "Hungarian": ("hu", ""), "Turkish": ("tr", ""),
        "Turkish-QWERTY-PC": ("tr", ""), "Russian": ("ru", "mac"), "RussianWin": ("ru", ""), "Ukrainian": ("ua", ""),
        "Greek": ("gr", ""), "Hebrew": ("il", ""), "Arabic": ("ara", "mac"), "Canadian": ("ca", "eng"),
        "Canadian-CSA": ("ca", ""), "Icelandic": ("is", "mac"), "Estonian": ("ee", ""), "Latvian": ("lv", ""),
        "Lithuanian": ("lt", ""), "Slovak": ("sk", ""), "Slovenian": ("si", ""), "Croatian": ("hr", ""), "Romanian": ("ro", ""),
        "Bulgarian": ("bg", ""), "Serbian": ("rs", ""), "Japanese": ("jp", "mac"), "Korean": ("kr", ""),
    ]
}
