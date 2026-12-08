import Foundation

// Docker's pull messages, folded into one progress bar per layer.
nonisolated enum ImagePull {
    static func query(for reference: String) -> String {
        if let at = reference.firstIndex(of: "@") {
            return "fromImage=\(String(reference[..<at]).urlQueryValue)&tag=\(String(reference[reference.index(after: at)...]).urlQueryValue)"
        }
        let repository = DockerReading.repository(of: reference)
        let tag = repository == reference ? "latest" : String(reference.dropFirst(repository.count + 1))
        return "fromImage=\(repository.urlQueryValue)&tag=\(tag.urlQueryValue)"
    }

    static func apply(_ message: DockerRecords.PullMessage, to progress: inout PullProgress) {
        if let error = message.error {
            progress.failure = error
            return
        }
        guard let id = message.id, id.count == 12, let status = message.status else { return }
        let index = progress.layers.firstIndex { $0.id == id } ?? {
            progress.layers.append(PullProgress.Layer(id: id, size: 0, done: 0))
            return progress.layers.count - 1
        }()
        switch status {
        case "Downloading":
            if let total = message.progressDetail?.total, total > 0 { progress.layers[index].size = total }
            progress.layers[index].done = message.progressDetail?.current ?? progress.layers[index].done
        case "Download complete", "Verifying Checksum", "Pull complete", "Already exists":
            progress.layers[index].size = max(progress.layers[index].size, 1)
            progress.layers[index].done = progress.layers[index].size
        default:
            break
        }
    }
}
