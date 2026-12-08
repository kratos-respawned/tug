import Synchronization

final class IdleStop: Sendable {
    private struct State {
        var clients = 0
        // nil until the guest has reported, so a VM still booting is never idle.
        var runningContainers: Int?
        var runningMachines = 0
        var guiSessions = 0
        var changes = 0

        var isIdle: Bool { clients == 0 && runningContainers == 0 && runningMachines == 0 && guiSessions == 0 }
    }

    private let state = Mutex(State())
    private let timeout: Duration
    private let stop: @Sendable () async -> Void

    init(timeout: Duration, stop: @escaping @Sendable () async -> Void) {
        self.timeout = timeout
        self.stop = stop
    }

    func clientConnected() { update { $0.clients += 1 } }
    func clientDisconnected() { update { $0.clients -= 1 } }
    func containersRunning(_ count: Int) { update { $0.runningContainers = count } }
    func machinesRunning(_ count: Int) { update { $0.runningMachines = count } }
    func guiSessionsRunning(_ count: Int) { update { $0.guiSessions = count } }

    private func update(_ change: (inout State) -> Void) {
        let (idle, changes) = state.withLock { state in
            change(&state)
            state.changes += 1
            return (state.isIdle, state.changes)
        }
        guard idle else { return }
        Task { [self] in
            try? await Task.sleep(for: timeout)
            if state.withLock({ $0.changes == changes }) { await stop() }
        }
    }
}
