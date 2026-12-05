import Foundation
import IOKit.pwr_mgt
import notify

// notifyd and IOKit, because both work in a launchd agent without a window server.
final class ClockFollower: @unchecked Sendable {
    // Set once in init, then read only on `queue`.
    private let queue = DispatchQueue(label: "clock follower")
    private let changed: @Sendable () -> Void
    private var rootPort: io_connect_t = 0

    init(changed: @escaping @Sendable () -> Void) {
        self.changed = changed
        var token: Int32 = 0
        notify_register_dispatch(kNotifyClockSet, &token, queue) { _ in changed() }

        var notifier: io_object_t = 0
        var port: IONotificationPortRef?
        rootPort = IORegisterForSystemPower(Unmanaged.passUnretained(self).toOpaque(), &port, { context, _, message, argument in
            let follower = Unmanaged<ClockFollower>.fromOpaque(context!).takeUnretainedValue()
            follower.powerEvent(message, argument)
        }, &notifier)
        if let port { IONotificationPortSetDispatchQueue(port, queue) }
    }

    private func powerEvent(_ message: natural_t, _ argument: UnsafeMutableRawPointer?) {
        switch message {
        case PowerMessage.hasPoweredOn:
            changed()
        case PowerMessage.canSleep, PowerMessage.willSleep:
            // Sleep waits up to 30 s for every registered client that does not answer.
            IOAllowPowerChange(rootPort, Int(bitPattern: argument))
        default:
            break
        }
    }
}

private enum PowerMessage {
    static let canSleep: natural_t = 0xe000_0270
    static let willSleep: natural_t = 0xe000_0280
    static let hasPoweredOn: natural_t = 0xe000_0300
}
