import Foundation
import TugCore

// What only tugd knows about a container: its clock, the translator an x86 image runs under, where ports really open.
nonisolated struct TugFacts: Equatable, Sendable {
    var clocks: [String: Int64] = [:]
    var translator = Translator.fex
    var fexWorks = true
    var portsOnAllAddresses = false

    init() {}

    init(_ status: Status) {
        clocks = Dictionary(status.containers.map { (String($0.name.trimmingPrefix("/")), $0.offsetSeconds) }, uniquingKeysWith: { first, _ in first })
        translator = status.translator.lowercased().hasPrefix("qemu") ? .qemu : .fex
        fexWorks = !status.translator.contains("FEX did not start")
        portsOnAllAddresses = status.settings?.portsOnAllAddresses ?? false
    }

    func dressed(_ container: Container, architecture: String?) -> Container {
        var dressed = container
        if container.labels["tug.clock"] == "none" {
            dressed.clock = .cannotShift
        } else if !container.state.canStart, let offset = clocks[container.name], offset != 0 {
            dressed.clock = .shifted(by: TimeInterval(offset))
        } else {
            dressed.clock = .followsMac
        }
        if architecture == "amd64" {
            let label = container.labels["tug.x86"].flatMap(Translator.init(rawValue:))
            let chosen = fexWorks ? label ?? translator : .qemu
            dressed.platform = .x86(running: chosen, nextStart: chosen)
        }
        dressed.ports = container.ports.map { port in
            var port = port
            port.onAllAddresses = port.onAllAddresses && portsOnAllAddresses
            return port
        }
        return dressed
    }
}
