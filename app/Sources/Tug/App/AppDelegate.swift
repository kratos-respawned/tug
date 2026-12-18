import AppKit

final class AppDelegate: NSObject, NSApplicationDelegate {
    let choice: EngineChoice

    // -TugHome <folder> points the app at a hand-started tugd, as TUG_HOME does for the tug command.
    override init() {
        if let home = UserDefaults.standard.string(forKey: "TugHome") { setenv("TUG_HOME", home, 1) }
        choice = EngineChoice()
        super.init()
    }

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
