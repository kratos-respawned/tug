import AppKit
import Testing
@testable import tugapp
import TugWire

// Windows here are never ordered in, so the tests show nothing on the screen.
@MainActor
struct AndroidWindowTests {
    private final class Sent {
        var configures: [Configure] = []
    }

    private let phone = CGSize(width: 540, height: 1200)

    private func window(appId: String, decoration: WindowFields.Decoration = .client) -> (Toplevel, Sent) {
        let sent = Sent()
        let send: (HostMessage, UInt32) -> Void = { message, _ in
            if case .configure(let configure) = message { sent.configures.append(configure) }
        }
        let input = Input(appKeys: .mac, clipboard: Clipboard(), measurements: Measurements(), send: send)
        let fields = WindowFields(title: "PagarBook", appId: appId, decoration: decoration)
        return (Toplevel(id: 1, fields: fields, input: input, send: send), sent)
    }

    // A window never ordered in gets no resize notification from AppKit, so the test hands it over.
    private func resize(_ toplevel: Toplevel, to size: CGSize) {
        let window = toplevel.window
        window.setFrame(window.frameRect(forContentRect: NSRect(origin: .zero, size: size)), display: false)
        toplevel.windowDidResize(Notification(name: NSWindow.didResizeNotification, object: window))
    }

    @Test func `a phone-sized app is scaled to fit a short screen, never above 1:1`() {
        let userScreen = CGSize(width: 1512 - 32, height: 945 - 28 - 32)
        #expect((Toplevel.zoom(showing: phone, in: userScreen) * 1200).rounded() == 885)
        #expect(Toplevel.zoom(showing: phone, in: CGSize(width: 3000, height: 3000)) == 1)
        #expect(Toplevel.zoom(showing: phone, in: CGSize(width: 270, height: 3000)) == 0.5)
    }

    @Test func `an Android window has a Mac title bar with the app's name`() {
        let (toplevel, _) = window(appId: "waydroid.com.pagarbook")
        defer { toplevel.close() }
        #expect(toplevel.window.styleMask.isSuperset(of: [.titled, .closable, .miniaturizable, .resizable]))
        #expect(toplevel.window.title == "PagarBook")
    }

    @Test func `resizing an Android window scales the app, and input lands where the app drew it`() {
        let (toplevel, sent) = window(appId: "waydroid.com.pagarbook")
        defer { toplevel.close() }
        toplevel.scaleToScreen(phone)
        resize(toplevel, to: CGSize(width: 100, height: 100))
        resize(toplevel, to: CGSize(width: 270, height: 600))
        #expect(toplevel.view.zoom == 0.5)
        #expect(toplevel.view.surfacePoint(inWindow: CGPoint(x: 135, y: 300)) == CGPoint(x: 270, y: 600))
        #expect(toplevel.view.surfacePoint(inWindow: CGPoint(x: 270, y: 0)) == CGPoint(x: 540, y: 1200))
        #expect(!sent.configures.isEmpty)
        #expect(sent.configures.allSatisfy { $0.width == 540 && $0.height == 1200 })
    }

    @Test func `a Linux window keeps the decorations it asked for, at 1:1`() {
        let (client, _) = window(appId: "foot")
        let (server, _) = window(appId: "org.gnome.Calculator", decoration: .server)
        defer { client.close(); server.close() }
        #expect(!client.window.styleMask.contains(.titled))
        #expect(server.window.styleMask.contains(.titled))
        resize(client, to: CGSize(width: 270, height: 600))
        #expect(client.view.zoom == 1)
        #expect(client.view.surfacePoint(inWindow: CGPoint(x: 135, y: 300)) == CGPoint(x: 135, y: 300))
    }
}
