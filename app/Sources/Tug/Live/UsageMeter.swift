import Foundation
import Observation

// One Docker stats stream per running container that is on screen, published at most once a second.
@Observable
final class UsageMeter {
    private(set) var usage: [Container.ID: Usage] = [:]

    @ObservationIgnored private let docker = Docker()
    @ObservationIgnored private var onScreen: Set<Container.ID> = []
    @ObservationIgnored private var running: Set<Container.ID> = []
    @ObservationIgnored private var isVisible = false
    @ObservationIgnored private var watchers: [Container.ID: [UUID: AsyncStream<Usage>.Continuation]] = [:]
    @ObservationIgnored private var streams: [Container.ID: (token: UUID, task: Task<Void, Never>)] = [:]
    @ObservationIgnored private var fresh: [Container.ID: Usage] = [:]
    @ObservationIgnored private let later = Later()

    func show(_ ids: Set<Container.ID>) {
        onScreen = ids
        reconcile()
    }

    func setVisible(_ visible: Bool) {
        isVisible = visible
        reconcile()
    }

    func setRunning(_ containers: [Container]) {
        let ids = Set(containers.filter { $0.state == .running }.map(\.id))
        guard ids != running else { return }
        running = ids
        reconcile()
    }

    func watch(_ id: Container.ID) -> AsyncStream<Usage> {
        let (stream, continuation) = AsyncStream.makeStream(of: Usage.self, bufferingPolicy: .bufferingNewest(8))
        let token = UUID()
        watchers[id, default: [:]][token] = continuation
        continuation.onTermination = { [weak self] _ in
            Task { @MainActor in
                self?.watchers[id]?[token] = nil
                if self?.watchers[id]?.isEmpty == true { self?.watchers[id] = nil }
                self?.reconcile()
            }
        }
        reconcile()
        return stream
    }

    func stopAll() {
        running = []
        reconcile()
    }

    private func reconcile() {
        let wanted = isVisible ? onScreen.union(watchers.keys).intersection(running) : []
        for (id, stream) in streams where !wanted.contains(id) {
            stream.task.cancel()
            streams[id] = nil
        }
        for id in wanted where streams[id] == nil {
            let token = UUID()
            let task = Task { [weak self, docker] in
                await Self.measure(id, docker: docker) { sample in self?.deliver(sample, for: id) }
                // Docker ends the stream when the container stops; the next change of state starts a new one.
                if self?.streams[id]?.token == token { self?.streams[id] = nil }
            }
            streams[id] = (token, task)
        }
        let kept = usage.filter { wanted.contains($0.key) }
        if kept.count != usage.count { usage = kept }
    }

    @concurrent private nonisolated static func measure(_ id: Container.ID, docker: Docker,
                                                        deliver: @escaping @MainActor (Usage) -> Void) async {
        var reading = UsageReading()
        do {
            for try await line in docker.lines(.get, "/containers/\(id)/stats?stream=1", route: .quiet) {
                guard let record = try? JSONDecoder().decode(DockerRecords.Stats.self, from: line), let sample = reading.next(record) else { continue }
                await deliver(sample)
            }
        } catch {}
    }

    private func deliver(_ sample: Usage, for id: Container.ID) {
        guard streams[id] != nil else { return }
        fresh[id] = sample
        watchers[id]?.values.forEach { $0.yield(sample) }
        later.once("publish", after: .seconds(1)) { [weak self] in
            guard let self else { return }
            usage.merge(fresh.filter { streams[$0.key] != nil }) { $1 }
            fresh = [:]
        }
    }
}

// Rates need the sample before, so each stream keeps its own.
nonisolated struct UsageReading {
    private var previous: (time: Date, networkIn: UInt64, networkOut: UInt64, diskRead: UInt64, diskWrite: UInt64)?

    mutating func next(_ stats: DockerRecords.Stats) -> Usage? {
        guard let time = stats.read.flatMap({ LogLineReader.timestamp(Array($0.utf8)[...]) }) else { return nil }
        let networkIn = stats.networks?.values.reduce(0) { $0 + ($1.rx_bytes ?? 0) } ?? 0
        let networkOut = stats.networks?.values.reduce(0) { $0 + ($1.tx_bytes ?? 0) } ?? 0
        let entries = stats.blkio_stats?.io_service_bytes_recursive ?? []
        let diskRead = entries.filter { $0.op?.lowercased() == "read" }.reduce(0) { $0 + ($1.value ?? 0) }
        let diskWrite = entries.filter { $0.op?.lowercased() == "write" }.reduce(0) { $0 + ($1.value ?? 0) }
        defer { previous = (time, networkIn, networkOut, diskRead, diskWrite) }

        var usage = Usage(cpu: Self.cpu(stats), memory: Self.memory(stats), time: time)
        if let previous, case let seconds = time.timeIntervalSince(previous.time), seconds > 0 {
            func rate(_ now: UInt64, _ before: UInt64) -> Double { Double(now >= before ? now - before : 0) / seconds / 1_048_576 }
            usage.networkIn = rate(networkIn, previous.networkIn)
            usage.networkOut = rate(networkOut, previous.networkOut)
            usage.diskRead = rate(diskRead, previous.diskRead)
            usage.diskWrite = rate(diskWrite, previous.diskWrite)
        }
        return usage
    }

    // Docker's own formula: the share of all of the VM's CPUs, scaled to percent of one.
    private static func cpu(_ stats: DockerRecords.Stats) -> Double {
        guard let now = stats.cpu_stats, let before = stats.precpu_stats,
              let used = now.cpu_usage?.total_usage, let usedBefore = before.cpu_usage?.total_usage,
              let system = now.system_cpu_usage, let systemBefore = before.system_cpu_usage,
              used >= usedBefore, system > systemBefore else { return 0 }
        return Double(used - usedBefore) / Double(system - systemBefore) * Double(now.online_cpus ?? 1) * 100
    }

    // As docker stats shows it: without file cache the kernel can drop.
    private static func memory(_ stats: DockerRecords.Stats) -> Int64 {
        guard let memory = stats.memory_stats, let usage = memory.usage else { return 0 }
        let cache = memory.stats?["inactive_file"] ?? memory.stats?["total_inactive_file"] ?? 0
        return max(0, usage - cache)
    }
}
