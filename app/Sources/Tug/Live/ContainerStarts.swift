import Foundation

// Lets a log reader wait, without polling, until its stopped container runs again.
final class ContainerStarts {
    private var waiting: [UUID: (container: Container.ID, resume: CheckedContinuation<Void, Never>)] = [:]

    func next(of container: Container.ID) async {
        let token = UUID()
        await withTaskCancellationHandler {
            await withCheckedContinuation { waiting[token] = (container, $0) }
        } onCancel: {
            Task { @MainActor in self.release(token) }
        }
    }

    func started(_ container: Container.ID) {
        for (token, waiter) in waiting where waiter.container == container { release(token) }
    }

    func releaseAll() {
        waiting.keys.forEach(release)
    }

    private func release(_ token: UUID) {
        waiting.removeValue(forKey: token)?.resume.resume()
    }
}
