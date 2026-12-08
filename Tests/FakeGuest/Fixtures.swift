import Foundation
import TugWire

// One example of every message, as docs/window-protocol.md describes them.
enum Fixtures {
    enum Sample {
        case guest(GuestMessage, surface: UInt32)
        case host(HostMessage, surface: UInt32)

        var bytes: Data {
            switch self {
            case .guest(let message, let surface): message.encoded(surface: surface)
            case .host(let message, let surface): message.encoded(surface: surface)
            }
        }
    }

    static let all: [(name: String, sample: Sample)] = [
        ("host-hello", .host(.hello(HostHello(session: "s1", scale: 2, screen: Size(width: 1512, height: 982),
                                              keyboard: .init(layout: "us", variant: "", repeatDelay: 500, repeatRate: 30))), surface: 0)),
        ("host-hello-shared", .host(.hello(HostHello(session: "s1", scale: 2, screen: Size(width: 1512, height: 982),
                                                     keyboard: .init(layout: "us", variant: "", repeatDelay: 500, repeatRate: 30),
                                                     sharedFrames: true)), surface: 0)),
        ("guest-hello", .guest(.hello(GuestHello(session: "s1", name: "foot", appId: "foot")), surface: 0)),
        ("guest-hello-shared", .guest(.hello(GuestHello(session: "s1", name: "foot", appId: "foot", sharedFrames: true)), surface: 0)),
        ("toplevel", .guest(.toplevel(WindowFields(parent: 0, title: "foot", appId: "foot", geometry: Rect(x: 24, y: 24, width: 800, height: 600),
                                                   minWidth: 200, minHeight: 100, maxWidth: 0, maxHeight: 0, decoration: .client, states: [])),
                            surface: 7)),
        ("update", .guest(.update(WindowFields(title: "~/src — foot")), surface: 7)),
        ("popup", .guest(.popup(PopupPlacement(parent: 7, x: 40, y: 60, width: 180, height: 120, grab: true)), surface: 9)),
        ("remove", .guest(.remove, surface: 9)),
        ("frame-raw", .guest(.frame(rawFrame), surface: 7)),
        ("frame-lz4", .guest(.frame(compressedFrame), surface: 7)),
        ("frame-shared", .guest(.frame(Frame(sharedWidth: 64, height: 64, scale: 2, opaque: true,
                                             damage: [Rect(x: 0, y: 0, width: 64, height: 32), Rect(x: 8, y: 40, width: 16, height: 8)])),
                                surface: 7)),
        ("cursor", .guest(.cursor(shape: "text"), surface: 7)),
        ("cursor-image", .guest(.cursorImage(CursorImage(width: 2, height: 2, hotX: 1, hotY: 1, scale: 1,
                                                         pixels: Data(repeating: [0, 0, 0, 0xFF], count: 4))),
                                surface: 7)),
        ("move-request", .guest(.moveRequest, surface: 7)),
        ("resize-request", .guest(.resizeRequest(edges: "bottom-right"), surface: 7)),
        ("state-request", .guest(.stateRequest("maximized"), surface: 7)),
        ("bye", .guest(.bye(reason: "exited"), surface: 0)),
        ("clipboard-offer", .guest(.clipboard(.offer(ClipboardMessage.textTypes)), surface: 0)),
        ("clipboard-request", .host(.clipboard(.request(ClipboardMessage.textType)), surface: 0)),
        ("clipboard-data", .guest(.clipboard(.data(type: ClipboardMessage.textType, bytes: Data("Grüße, 東京 ✓".utf8))), surface: 0)),
        ("configure", .host(.configure(Configure(width: 1200, height: 800, states: ["activated"])), surface: 7)),
        ("close", .host(.close, surface: 7)),
        ("focus", .host(.focus(true), surface: 7)),
        ("pointer-motion", .host(.pointerMotion(x: 120.5, y: 44.25), surface: 7)),
        ("pointer-leave", .host(.pointerLeave, surface: 7)),
        ("pointer-button", .host(.pointerButton(button: 272, pressed: true), surface: 7)),
        ("pointer-axis", .host(.pointerAxis(Scroll(dx: 0, dy: -12.5, stepsX: 0, stepsY: 0, source: .finger, momentum: false, stop: false)),
                               surface: 7)),
        ("key", .host(.key(code: 46, pressed: true), surface: 7)),
        ("modifiers", .host(.modifiers(Modifiers(control: true)), surface: 7)),
        ("frame-done", .host(.frameDone, surface: 7)),
        ("output", .host(.output(Output(scale: 2, usable: Rect(x: -310, y: -120, width: 1512, height: 945))), surface: 7)),
        ("popup-dismiss", .host(.popupDismiss, surface: 9)),
        ("text-input", .guest(.textInput(TextInput(enabled: true, cursor: Rect(x: 120, y: 64, width: 2, height: 20))), surface: 7)),
        ("drag-status", .guest(.dragStatus(accepted: true), surface: 0)),
        ("text-commit", .host(.textCommit("é", replace: "e"), surface: 7)),
        ("text-preedit", .host(.textPreedit(Preedit(text: "かな", cursorBegin: 6, cursorEnd: 6)), surface: 7)),
        ("drag-enter", .host(.dragEnter(x: 200.5, y: 150, data: ["text/uri-list": "file:///Users/me/notes.txt\r\n",
                                                                  ClipboardMessage.textType: "/Users/me/notes.txt"]), surface: 7)),
        ("drag-motion", .host(.dragMotion(x: 210, y: 160.5), surface: 7)),
        ("drag-leave", .host(.dragLeave, surface: 7)),
        ("drop", .host(.drop, surface: 7)),
    ]

    static func write(to folder: URL) throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        for (name, sample) in all {
            try sample.bytes.write(to: folder.appending(path: "\(name).bin"))
        }
    }

    private static var rawFrame: Frame {
        var pixels = Data()
        for y in 0..<2 {
            for x in 0..<4 { pixels.append(contentsOf: [UInt8(x * 16), UInt8(y * 16), 0x80, 0xFF]) }
        }
        return Frame(width: 4, height: 2, scale: 2, opaque: false, damage: [Rect(x: 0, y: 0, width: 4, height: 2)], pixels: pixels, compress: false)
    }

    private static var compressedFrame: Frame {
        let pixels = Data(repeating: [0x20, 0x40, 0x60, 0xFF], count: 64 * 32) + Data(repeating: [0xFF, 0x00, 0x00, 0xFF], count: 16 * 8)
        return Frame(width: 64, height: 64, scale: 2, opaque: true,
                     damage: [Rect(x: 0, y: 0, width: 64, height: 32), Rect(x: 8, y: 40, width: 16, height: 8)], pixels: pixels, compress: true)
    }
}

extension Data {
    init(repeating pixel: [UInt8], count: Int) {
        self.init((0..<count).flatMap { _ in pixel })
    }
}
