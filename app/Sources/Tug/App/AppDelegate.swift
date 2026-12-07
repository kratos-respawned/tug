import AppKit

final class AppDelegate: NSObject, NSApplicationDelegate {
    let choice = EngineChoice()

    func applicationShouldTerminate(_ app: NSApplication) -> NSApplication.TerminateReply {
        guard !Self.isLogOutOrPowerOff, let stopping = choice.live.stopForQuit() else { return .terminateNow }
        Task {
            await stopping.value
            app.reply(toApplicationShouldTerminate: true)
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 5) { app.reply(toApplicationShouldTerminate: true) }
        return .terminateLater
    }

    // macOS stops tugd itself on log out, restart and shut down, so those quits must not wait for it.
    private static var isLogOutOrPowerOff: Bool {
        guard let event = NSAppleEventManager.shared().currentAppleEvent, event.eventID == kAEQuitApplication else { return false }
        return event.attributeDescriptor(forKeyword: kAEQuitReason) != nil
    }
}
