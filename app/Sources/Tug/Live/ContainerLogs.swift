import Foundation

// Follows one container's log: the last lines first, then new ones as they come, picking up again after a restart.
nonisolated struct ContainerLogs {
    static let history = 1_000
    static let biggestBatch = 5_000

    let docker: Docker
    let starts: ContainerStarts
    let container: Container.ID

    @concurrent func follow(into output: AsyncStream<[LogLine]>.Continuation) async {
        var nextID = 0
        var since: Date?
        while !Task.isCancelled {
            let from = since.map { "since=" + String(format: "%.9f", $0.timeIntervalSince1970 + 0.000_001) } ?? "tail=\(Self.history)"
            do {
                let response = try await docker.open(.get, "/containers/\(container)/logs?follow=1&stdout=1&stderr=1&timestamps=1&\(from)",
                                                     route: .quiet)
                var frames = LogFrames(isMultiplexed: response.head.header("content-type")?.contains("raw-stream") != true)
                for try await piece in response.body {
                    let lines = Self.read(frames.feed(piece[...]), from: &nextID)
                    if let last = lines.last { since = last.time }
                    if !lines.isEmpty { output.yield(lines) }
                }
                let rest = Self.read(frames.finish(), from: &nextID)
                if let last = rest.last { since = last.time }
                if !rest.isEmpty { output.yield(rest) }
            } catch let error as DockerError where error.status == 404 {
                break
            } catch {
                guard !Task.isCancelled else { break }
            }
            await starts.next(of: container)
        }
        output.finish()
    }

    private static func read(_ raw: [RawLogLine], from nextID: inout Int) -> [LogLine] {
        let kept = raw.suffix(biggestBatch)
        nextID += raw.count - kept.count
        defer { nextID += kept.count }
        return kept.enumerated().map { LogLineReader.line($0.element, id: nextID + $0.offset) }
    }
}
