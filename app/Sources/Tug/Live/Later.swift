import Foundation

// Runs a piece of work once after a short wait, however often it is asked for in between.
final class Later {
    private var pending: [String: Task<Void, Never>] = [:]

    func once(_ key: String, after delay: Duration, _ work: @escaping () async -> Void) {
        guard pending[key] == nil else { return }
        pending[key] = Task {
            try? await Task.sleep(for: delay)
            guard !Task.isCancelled else { return }
            pending[key] = nil
            await work()
        }
    }

    func cancelAll() {
        pending.values.forEach { $0.cancel() }
        pending = [:]
    }
}
