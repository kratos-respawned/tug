import Foundation
import TugCore

// Wakes the app when tugd creates or removes its sockets, so nothing polls while the engine is down.
final class HomeWatcher {
    private let source: (any DispatchSourceFileSystemObject)?

    init(changed: @escaping @MainActor () -> Void) {
        let folder = open(Paths.home.path, O_EVTONLY)
        guard folder >= 0 else {
            source = nil
            return
        }
        let source = DispatchSource.makeFileSystemObjectSource(fileDescriptor: folder, eventMask: [.write, .delete, .rename], queue: .main)
        source.setEventHandler { MainActor.assumeIsolated { changed() } }
        source.setCancelHandler { close(folder) }
        source.resume()
        self.source = source
    }

    deinit {
        source?.cancel()
    }
}
