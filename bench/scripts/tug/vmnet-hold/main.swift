import Foundation
import vmnet

// Usage: vmnet-hold SUBNET   Holds a shared vmnet network on SUBNET/24 until killed, like another VM tool would.
let base = CommandLine.arguments[1].split(separator: ".").dropLast().joined(separator: ".")
let description = xpc_dictionary_create(nil, nil, 0)
xpc_dictionary_set_uint64(description, vmnet_operation_mode_key, UInt64(operating_modes_t.VMNET_SHARED_MODE.rawValue))
xpc_dictionary_set_string(description, vmnet_start_address_key, "\(base).1")
xpc_dictionary_set_string(description, vmnet_end_address_key, "\(base).254")
xpc_dictionary_set_string(description, vmnet_subnet_mask_key, "255.255.255.0")
let interface = vmnet_start_interface(description, .main) { status, _ in
    print(status == .VMNET_SUCCESS ? "holding \(base).0/24" : "vmnet status \(status.rawValue)")
    fflush(stdout)
    if status != .VMNET_SUCCESS { exit(1) }
}
signal(SIGTERM, SIG_IGN)
let stop = DispatchSource.makeSignalSource(signal: SIGTERM, queue: .main)
stop.setEventHandler {
    guard let interface else { exit(0) }
    vmnet_stop_interface(interface, .main) { _ in exit(0) }
}
stop.resume()
dispatchMain()
